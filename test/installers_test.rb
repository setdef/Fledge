# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/stand_in_program"

class InstallersTest < Minitest::Test
  MACOS = Fledge::Platform.find("arm64-darwin")
  # What apt show tells of a console app's .deb.
  ABOUT = "description \"x\"\npublisher \"x\"\nlicense \"MIT\"\nhomepage \"https://example.com\"\n"
  LINUX = Fledge::Platform.find("aarch64-linux")
  WINDOWS = Fledge::Platform.find("x64-mingw-ucrt")

  def app(dir, kdl)
    root = FakeApp.write(dir)
    File.write(File.join(root, "fledge.kdl"), kdl)
    Fledge::App.at(root)
  end

  # Tauri builds every installer a platform has unless told otherwise,
  # and an AppImage only a build on an opt-in runtime has the tools for.
  def test_a_windowed_app_gets_every_installer_its_platform_has
    Dir.mktmpdir do |dir|
      windowed = app(dir, "kind windowed\nidentifier \"com.example.Hello\"\n")

      assert_equal [["dmg"], [], ["nsis"]], [MACOS, LINUX, WINDOWS].map { |platform| Fledge::Installers.formats(windowed, platform) }
    end
  end

  def test_a_windowed_app_that_opts_in_gets_an_appimage_too
    Dir.mktmpdir do |dir|
      opted = app(dir, "kind windowed\nidentifier \"com.example.Hello\"\naccept-additional-license-obligations { opt-in-components }\n")

      assert_equal [["dmg"], ["appimage"], ["nsis"]], [MACOS, LINUX, WINDOWS].map { |platform| Fledge::Installers.formats(opted, platform) }
    end
  end

  def test_a_project_that_lists_appimage_without_opting_in_is_refused_before_anything_is_built
    Dir.mktmpdir do |dir|
      listed = app(dir, "kind windowed\nidentifier \"com.example.Hello\"\ninstallers dmg appimage\n")

      error = assert_raises(Fledge::Error) { Fledge::Installers.check(listed, LINUX) }

      assert_equal "#{File.join(listed.root, 'fledge.kdl')}: installers has appimage, which only a build on the opt-in runtime writes, " \
        "since AppImage's runtime links libfuse, which is under the LGPL-2.1.\n" \
        "To build on the opt-in runtime, write accept-additional-license-obligations { opt-in-components } at the top level of fledge.kdl. " \
        "Otherwise, take appimage out of installers.", error.message
    end
  end

  # An AppImage is a Linux installer, so a Mac's or Windows' build of the
  # same list has nothing to refuse, and a project that opts in has the
  # tools.
  def test_nothing_is_refused_where_the_appimage_is_not_written_or_the_project_opted_in
    Dir.mktmpdir do |dir|
      listed = app(dir, "kind windowed\nidentifier \"com.example.Hello\"\ninstallers dmg nsis appimage\n")
      [MACOS, WINDOWS].each { |platform| assert_nil Fledge::Installers.check(listed, platform) }
    end
    Dir.mktmpdir do |dir|
      opted = app(dir, "kind windowed\nidentifier \"com.example.Hello\"\ninstallers appimage\naccept-additional-license-obligations { opt-in-components }\n")
      assert_nil Fledge::Installers.check(opted, LINUX)
    end
    Dir.mktmpdir do |dir|
      assert_nil Fledge::Installers.check(app(dir, "kind windowed\nidentifier \"com.example.Hello\"\n"), LINUX)
    end
  end

  def test_fledge_kdl_chooses_the_installers_or_none
    Dir.mktmpdir do |dir|
      chosen = app(dir, "kind windowed\nidentifier \"com.example.Hello\"\ninstallers nsis\n")

      assert_equal [[], [], ["nsis"]], [MACOS, LINUX, WINDOWS].map { |platform| Fledge::Installers.formats(chosen, platform) }
    end
    Dir.mktmpdir do |dir|
      none = app(dir, "kind windowed\nidentifier \"com.example.Hello\"\ninstallers\n")

      assert_empty Fledge::Installers.formats(none, WINDOWS)
    end
  end

  # A .deb and an .rpm are asked for, and are for glibc Linux, so a list that
  # asks for them builds neither on musl, as it builds no setup program on a Mac.
  def test_a_deb_and_an_rpm_are_asked_for_and_are_for_glibc_linux
    Dir.mktmpdir do |dir|
      chosen = app(dir, "kind windowed\nidentifier \"com.example.Hello\"\ninstallers dmg nsis appimage deb rpm\n")
      musl = Fledge::Platform.new(name: "x86_64-linux-musl")

      assert_equal [["dmg"], %w[appimage deb rpm], ["nsis"], ["appimage"]], [MACOS, LINUX, WINDOWS, musl].map { |platform| Fledge::Installers.formats(chosen, platform) }
      assert_empty Fledge::Config::DEFAULT_INSTALLERS & %w[deb rpm]
    end
  end

  # license-file is read as UTF-8, without a byte order mark a Windows
  # editor may have written; a missing or non-UTF-8 file fails, naming
  # the key.
  def test_the_license_file_is_read_as_utf8_text
    Dir.mktmpdir do |dir|
      licensed = app(dir, "license-file \"docs/LICENSE.txt\"\n")
      FileUtils.mkdir_p(File.join(licensed.root, "docs"))
      error = assert_raises(Fledge::Error) { Fledge::Installers.license(licensed) }
      assert_equal "#{File.join(licensed.root, 'fledge.kdl')}: license-file names docs/LICENSE.txt, which is not a file in #{licensed.root}", error.message

      File.binwrite(File.join(licensed.root, "docs/LICENSE.txt"), "#{Fledge::Nsis::BOM}Copyright © Me\n")
      assert_equal "Copyright © Me\n", Fledge::Installers.license(licensed)
      File.binwrite(File.join(licensed.root, "docs/LICENSE.txt"), "Copyright \xA9 Me\n".b)
      assert_match(%r{license-file names docs/LICENSE\.txt, which is not UTF-8 text}, assert_raises(Fledge::Error) { Fledge::Installers.license(licensed) }.message)
      assert_nil Fledge::Installers.license(app(File.join(dir, "other").tap { |other| FileUtils.mkdir_p(other) }, "name A\n"))
    end
  end

  # A refusal names the node as fledge.kdl spells it, with hyphens.
  def test_a_missing_deb_changelog_is_named_as_fledge_kdl_spells_it
    Dir.mktmpdir do |dir|
      logged = app(dir, "kind windowed\nidentifier \"com.example.Hello\"\nlinux {\n    deb-changelog \"CHANGELOG.md\"\n}\n")
      error = assert_raises(Fledge::Error) { Fledge::Installers.write("deb", app: logged, folder: File.join(dir, "out"), platform: LINUX, tools: nil, glibc: "2.28", timestamped: false) }

      assert_equal "#{File.join(logged.root, 'fledge.kdl')}: linux: deb-changelog names CHANGELOG.md, which is not a file in #{logged.root}", error.message
    end
  end

  # An MSIX package needs a publisher only the developer can name, so it
  # is asked for, and is for Windows.
  def test_an_msix_is_asked_for_and_is_for_windows
    Dir.mktmpdir do |dir|
      chosen = app(dir, "kind windowed\nidentifier \"com.example.Hello\"\ninstallers dmg nsis appimage msix\nwindows {\n    msix publisher=\"CN=Example\"\n}\n")
      arm64 = Fledge::Platform.find("aarch64-mingw-ucrt")

      assert_equal [["dmg"], ["appimage"], %w[nsis msix], %w[nsis msix]], [MACOS, LINUX, WINDOWS, arm64].map { |platform| Fledge::Installers.formats(chosen, platform) }
      refute_includes Fledge::Config::DEFAULT_INSTALLERS, "msix"
    end
  end

  # What the setup program Installers.write has the runtime's makensis
  # compile, for an app whose fledge.kdl ends with +kdl+, signed with
  # +signing+: a stand-in makensis prints the script back and fails, as
  # makensis does for a script it refuses, which the error then shows.
  def setup_script(dir, kdl, signing: nil)
    windowed = app(dir, "kind windowed\nidentifier \"com.example.Hello\"\n#{kdl}")
    folder = FileUtils.mkdir_p(File.join(dir, "Hello-x64-mingw-ucrt")).first
    tools = File.join(dir, "tools")
    StandInProgram.write(File.join(tools, "nsis", "Bin", "makensis.exe"), "print File.binread(ARGV.last)\nexit 1\n")

    assert_raises(Fledge::Error) { Fledge::Installers.write("nsis", app: windowed, folder:, platform: WINDOWS, tools:, signing:, timestamped: false) }.message
  end

  # LZMA's compressor is under the CPL-1.0, which only an opt-in runtime
  # may hold.
  def test_a_setup_program_is_compressed_with_lzma_only_on_an_opt_in_runtime
    Dir.mktmpdir do |dir|
      default = setup_script(File.join(dir, "default"), "")
      opted = setup_script(File.join(dir, "opted"), "accept-additional-license-obligations { opt-in-components }\n")

      assert_includes default.lines.map(&:chomp), "SetCompressor /SOLID bzip2"
      assert_includes opted.lines.map(&:chomp), "SetCompressor /SOLID lzma"
    end
  end

  # A Mac's signing identity, which a build passes to every installer,
  # signs no setup program.
  def test_a_setup_program_is_signed_with_a_windows_signer_alone
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "signtool.exe"), "")
      windows = Fledge::WindowsSigning.new("0123456789ABCDEF0123456789ABCDEF01234567", env: { "PATH" => dir })

      assert_includes setup_script(File.join(dir, "windows"), "", signing: windows), "!finalize '#{windows.command_line}' = 0"
      refute_includes setup_script(File.join(dir, "mac"), "", signing: Fledge::MacSigning.new("Developer ID Application: Example")), "finalize"
    end
  end

  def test_a_console_app_gets_none
    Dir.mktmpdir do |dir|
      assert_empty Fledge::Installers.formats(Fledge::App.at(FakeApp.write(dir)), MACOS)
    end
  end

  # A console app has a .deb and an .rpm when it asks for them, for glibc
  # Linux, and no other installer anywhere.
  def test_a_console_app_that_asks_gets_its_packages_alone
    Dir.mktmpdir do |dir|
      asked = app(dir, "installers deb rpm\n#{ABOUT}")
      musl = Fledge::Platform.new(name: "x86_64-linux-musl")

      assert_equal [[], %w[deb rpm], [], []], [MACOS, LINUX, WINDOWS, musl].map { |platform| Fledge::Installers.formats(asked, platform) }
    end
    Dir.mktmpdir { |dir| assert_empty Fledge::Installers.formats(app(dir, ""), LINUX) }
  end

  # A project's windowed program asks for the installers, so a console
  # program of it built alone gets none, and needs nothing that a .deb would.
  def test_a_console_program_built_alone_from_a_windowed_apps_project_gets_no_installer
    Dir.mktmpdir do |dir|
      root = FakeApp.write(dir)
      FileUtils.mkdir_p(File.join(root, "bin"))
      File.write(File.join(root, "bin/cli"), "")
      File.write(File.join(root, "fledge.kdl"), "installers dmg nsis deb\n" \
        "program \"main.rb\" name=Game kind=windowed identifier=\"com.example.Game\"\nprogram \"bin/cli\" name=\"game-cli\"\n")

      alone = Fledge::App.at(File.join(root, "bin/cli"))

      assert_empty Fledge::Installers.formats(alone, LINUX)
      assert_nil Fledge::Installers.check(alone, LINUX)
      assert_equal ["deb"], Fledge::Installers.formats(Fledge::App.at(root), LINUX)
    end
  end

  def test_a_program_built_alone_from_console_apps_gets_their_packages
    Dir.mktmpdir do |dir|
      root = FakeApp.write(dir)
      FileUtils.mkdir_p(File.join(root, "bin"))
      File.write(File.join(root, "bin/cli"), "")
      File.write(File.join(root, "fledge.kdl"), "installers deb\nprogram \"main.rb\" name=\"game\"\nprogram \"bin/cli\" name=\"game-cli\"\n")

      assert_equal ["deb"], Fledge::Installers.formats(Fledge::App.at(File.join(root, "bin/cli")), LINUX)
    end
  end

  def test_each_is_named_after_the_archive
    assert_equal ["A-arm64-darwin.dmg", "A-x64-mingw-ucrt-setup.exe", "A-aarch64-linux.AppImage", "A-aarch64-linux.deb", "A-aarch64-linux.rpm", "A-x64-mingw-ucrt.msix"],
      [["dmg", MACOS], ["nsis", WINDOWS], ["appimage", LINUX], ["deb", LINUX], ["rpm", LINUX], ["msix", WINDOWS]].map { |format, platform| Fledge::Installers.file_name(format, "A-#{platform}") }
  end
end
