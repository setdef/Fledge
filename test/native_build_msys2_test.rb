# frozen_string_literal: true

require_relative "test_helper"

# Where a gem's build on Windows finds MSYS2, and the environment it
# builds in, as RubyInstaller's start-up sets it up for gem install. The
# MSYS2s are folders made here, with the one file that marks one, so
# these run on any computer.
class NativeBuildMsys2Test < Minitest::Test
  MSYS2 = Fledge::NativeBuild::Msys2
  NONE = -> { [] }

  # A Ruby folder with nothing in or beside it, so that no test finds an
  # MSYS2 the computer has.
  def setup
    @nowhere = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@nowhere)
  end

  # Every place find looks, but those +places+ names, held empty: the
  # Ruby's folder, the drives, the installer's record, and Scoop's.
  def only(**places)
    { topdir: File.join(@nowhere, "ruby", "Ruby41-x64"), drives: [], installed: NONE, scoop: NONE }.merge(places)
  end

  def msys2(dir, name = "msys64")
    root = File.join(dir, name)
    FileUtils.mkdir_p(File.join(root, "usr", "bin"))
    File.write(File.join(root, "usr", "bin", "msys-2.0.dll"), "")
    root
  end

  def test_msys2_path_comes_first
    Dir.mktmpdir do |dir|
      named = msys2(dir, "named")
      on_path = msys2(dir, "on_path")

      assert_equal named, MSYS2.find({ "MSYS2_PATH" => named, "PATH" => on_path }, **only)
    end
  end

  # After MSYS2_PATH, an MSYS2 inside the Ruby's folder, then beside it,
  # each as msys64 and then msys32, as RubyInstaller's installer puts one,
  # and only then the drives' (C:\msys64, C:\msys32), and the installer's
  # record.
  def test_an_msys2_in_or_beside_the_rubys_folder_comes_next
    Dir.mktmpdir do |dir|
      topdir = File.join(dir, "rubies", "Ruby41-x64")
      drive = File.join(dir, "drive")
      on_drive = msys2(drive)
      registry = -> { raise "not asked" }

      assert_equal on_drive, MSYS2.find({}, **only(topdir:, drives: [drive], installed: registry))
      beside = msys2(File.dirname(topdir), "msys32")
      assert_equal beside, MSYS2.find({}, **only(topdir:, drives: [drive], installed: registry))
      inside = msys2(topdir, "msys64")
      assert_equal inside, MSYS2.find({}, **only(topdir:, installed: registry))
      assert_equal beside, MSYS2.find({ "MSYS2_PATH" => beside }, **only(topdir:, installed: registry))
    end
  end

  # The MSYS2 installer records its folder in the registry, as the
  # current user's uninstall entry or the computer's, which reg query
  # prints one key at a time, and an entry of another program, or of an
  # MSYS2 since deleted, is passed over.
  def test_an_installed_msys2_is_found_by_its_uninstall_entry
    Dir.mktmpdir do |dir|
      root = msys2(dir)
      listing = <<~TEXT.gsub("\n", "\r\n")

        HKEY_CURRENT_USER\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\Git_is1
            DisplayName    REG_SZ    Git
            InstallLocation    REG_SZ    #{dir}

        HKEY_CURRENT_USER\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{gone}
            DisplayName    REG_SZ    MSYS2 64bit
            InstallLocation    REG_SZ    #{File.join(dir, 'gone')}

        HKEY_CURRENT_USER\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{msys2}
            DisplayName    REG_SZ    MSYS2 64bit
            InstallLocation    REG_SZ    #{root}
            NoModify    REG_DWORD    0x1

      TEXT
      asked = []
      installed = MSYS2.installed_msys2s(query: -> (key) { ((asked << key) && (key == "HKCU\\#{MSYS2::UNINSTALL_KEYS.first}")) ? listing : "" })

      assert_equal [root], installed.call
      assert_equal %w[HKCU HKCU HKLM HKLM], asked.map { |key| key[/\A\w+/] }
      asked.clear
      assert_equal root, MSYS2.find({ "PATH" => "" }, **only(installed:, scoop: -> { raise "not asked" }))
    end
  end

  def test_a_folder_on_path_and_then_scoops_are_tried
    Dir.mktmpdir do |dir|
      root = msys2(dir)

      assert_equal root, MSYS2.find({ "PATH" => "C:/Windows;#{root}" }, **only)
      assert_equal root, MSYS2.find({}, **only(scoop: -> { [root] }))
      assert_nil MSYS2.find({ "PATH" => ";C:/Windows" }, **only(scoop: -> { [""] }))
    end
  end

  def test_no_msys2_says_where_to_get_one
    error = assert_raises(RuntimeError) do
      MSYS2.environment({}, platform: "x64-mingw-ucrt", ruby_bin: "C:/r/bin", **only)
    end

    assert_equal MSYS2::MISSING, error.message
  end

  # The variables RubyInstaller's start-up sets for UCRT64, with the
  # runtime's bin, the environment's, and MSYS2's own first on PATH.
  def test_the_environment_of_an_x64_build
    Dir.mktmpdir do |dir|
      root = msys2(dir)
      env = { "MSYS2_PATH" => root, "PATH" => "C:\\Windows", "TMP" => "C:\\Temp" }
      found = MSYS2.environment(env, platform: "x64-mingw-ucrt", ruby_bin: "C:/r/bin", **only,
        locale: -> (_bin) { "en_US.UTF-8\n" })

      win = root.tr("/", "\\")
      assert_equal "C:\\r\\bin;#{win}\\ucrt64\\bin;#{win}\\usr\\bin;C:\\Windows", found.fetch("PATH")
      assert_equal({
"RI_DEVKIT" => win,
"MSYSTEM" => "UCRT64",
"MSYSTEM_PREFIX" => "/ucrt64",
"MSYSTEM_CARCH" => "x86_64",
"MSYSTEM_CHOST" => "x86_64-w64-mingw32",
"MINGW_CHOST" => "x86_64-w64-mingw32",
"MINGW_PREFIX" => "/ucrt64",
"MINGW_PACKAGE_PREFIX" => "mingw-w64-ucrt-x86_64",
"PKG_CONFIG_PATH" => "/ucrt64/lib/pkgconfig:/ucrt64/share/pkgconfig",
"ACLOCAL_PATH" => "/ucrt64/share/aclocal:/usr/share/aclocal",
"MANPATH" => "/ucrt64/share/man",
"LANG" => "en_US.UTF-8",
},
        found.except("PATH"))
    end
  end

  # The pkg-config files the runtime holds for gems (OpenSSL's and
  # libyaml's) are looked in before MSYS2's, which has its own OpenSSL
  # on some computers, as the other desktops' builds find the runtime's.
  def test_the_runtimes_pkg_config_folder_comes_before_msys2s
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p([File.join(dir, "ruby", "bin"), File.join(dir, "ruby", "lib", "pkgconfig")])
      found = MSYS2.variables({ "PATH" => "X" }, root: "D:/m", platform: "x64-mingw-ucrt", ruby_bin: File.join(dir, "ruby", "bin"),
        locale: -> (_bin) {})

      assert_equal "#{File.join(dir, 'ruby', 'lib', 'pkgconfig')};/ucrt64/lib/pkgconfig:/ucrt64/share/pkgconfig", found.fetch("PKG_CONFIG_PATH")
    end
  end

  # ARM64's environment is CLANGARM64; RIDK_USE_PATH goes first on PATH;
  # a temporary folder named outside ASCII moves to MSYS2's, which gcc's
  # temporary files work in; and a locale without UTF-8 is C.
  def test_the_environment_of_an_arm64_build
    found = MSYS2.variables({ "PATH" => "X", "TMP" => "C:\\Tëmp", "RIDK_USE_PATH" => "C:\\u" },
      root: "D:/m", platform: "aarch64-mingw-ucrt", ruby_bin: "C:/r/bin", locale: -> (_bin) { "C\n" })

    assert_equal "C:\\u;C:\\r\\bin;D:\\m\\clangarm64\\bin;D:\\m\\usr\\bin;X", found.fetch("PATH")
    assert_equal %w[CLANGARM64 aarch64 aarch64-w64-mingw32 D:\\m\\tmp C], found.values_at("MSYSTEM", "MSYSTEM_CARCH", "MINGW_CHOST", "TMP", "LANG")
  end

  # A PATH that already holds the folders, in their order, keeps them
  # once, as when a build's script runs another.
  def test_a_path_that_holds_the_folders_keeps_them_once
    path = "C:\\r\\bin;D:\\m\\ucrt64\\bin;D:\\m\\usr\\bin;C:\\Windows"
    found = MSYS2.variables({ "PATH" => path }, root: "D:/m", platform: "x64-mingw-ucrt", ruby_bin: "C:/r/bin", locale: -> (_bin) {})

    assert_equal path, found.fetch("PATH")
  end

  # Windows' ENV.to_h names variables as Windows spells them, such as
  # Path and Tmp, and Windows reads every name in any case, so they are
  # read as PATH and TMP.
  def test_variables_are_read_in_any_case
    found = MSYS2.variables({ "Path" => "C:\\Windows", "Tmp" => "C:\\Temp", "ridk_use_path" => "C:\\x" }, root: "D:/m",
      platform: "x64-mingw-ucrt", ruby_bin: "C:/r/bin", locale: -> (_bin) {})

    assert_equal "C:\\x;C:\\r\\bin;D:\\m\\ucrt64\\bin;D:\\m\\usr\\bin;C:\\Windows", found.fetch("PATH")
    refute found.key?("TMP")
  end

  def test_no_tmp_and_no_locale
    found = MSYS2.variables({}, root: "D:/m", platform: "x64-mingw-ucrt", ruby_bin: "C:/r/bin", locale: -> (_bin) {})

    assert_equal "D:\\m\\tmp", found.fetch("TMP")
    refute found.key?("LANG")
    assert_equal "C:\\r\\bin;D:\\m\\ucrt64\\bin;D:\\m\\usr\\bin;", found.fetch("PATH")
  end

  # Neither tool is on a computer without MSYS2 or Scoop, and their
  # absence answers nothing. The tools' names here exist on no computer,
  # wherever Windows looks for programs.
  def test_scoop_and_locale_answer_nothing_when_missing
    Dir.mktmpdir do |dir|
      assert_nil MSYS2.locale(dir)
    end
    assert_empty MSYS2.scoop(command: "fledge-no-such-scoop")
    assert_equal "", MSYS2.reg_query("HKCU\\SOFTWARE", command: "fledge-no-such-reg")
  end
end
