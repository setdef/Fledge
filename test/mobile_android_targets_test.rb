# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/stand_in_android"

# The Android targets of a build (Fledge::MobileExtensions::Targets):
# what each takes from the runtime and the NDK, both stand-ins here.
# test/integration/mobile_extensions_build_test.rb compiles with real ones.
class MobileAndroidTargetsTest < Minitest::Test
  include StandInAndroid

  def test_the_aars_libraries_are_unpacked_with_no_program_of_the_computers
    ndk = stand_in_ndk("x86_64-linux")

    targets = without_path { Fledge::MobileExtensions::Targets.new(work: @work).call(stand_in_android_runtime, ndk) }

    assert_equal %w[arm64-v8a x86_64], targets.map(&:abi)
    targets.each { |target| assert_equal "libruby of #{target.abi}", File.binread(File.join(target.libdir, "libruby.so")) }
  end

  def test_a_linux_computers_ndk_gives_each_target_its_own_compiler_scripts
    ndk = stand_in_ndk("x86_64-linux")

    environment = android_targets(ndk).fetch("x86_64").environment

    assert_equal File.join(ndk.bin, "x86_64-linux-android34-clang"), environment.fetch("CC")
    assert_equal File.join(ndk.bin, "x86_64-linux-android34-clang++"), environment.fetch("CXX")
    assert_equal [File.join(ndk.bin, "llvm-ar"), File.join(ndk.bin, "llvm-ranlib")], environment.values_at("AR", "RANLIB")
    assert_equal "", environment.fetch("FLEDGE_EXEEXT")
  end

  # A gem's build may run pkg-config on what it built, and must find none of
  # this computer's libraries with it.
  def test_pkg_config_looks_in_no_folder_of_this_computers
    environment = android_targets(stand_in_ndk("x86_64-linux")).fetch("x86_64").environment

    refute_path_exists environment.fetch("PKG_CONFIG_LIBDIR")
    refute environment.key?("PKG_CONFIG")
    assert_equal %w[PKG_CONFIG_PATH PKG_CONFIG_SYSROOT_DIR], Fledge::MobileExtensions::FOREIGN.grep(/PKG_CONFIG/)
  end

  # Windows' NDK has, for each target, a shell script and a batch file,
  # which make can run only with a shell, so the compiler is clang.exe
  # itself, told its target.
  def test_a_windows_computers_ndk_gives_each_target_clang_told_its_target
    ndk = stand_in_ndk("x64-mingw-ucrt")

    environment = android_targets(ndk).fetch("arm64-v8a").environment

    target = "--target=aarch64-linux-android34"
    assert_equal "#{File.join(ndk.bin, 'clang.exe')} #{target}", environment.fetch("CC")
    assert_equal "#{File.join(ndk.bin, 'clang++.exe')} #{target}", environment.fetch("CXX")
    assert_equal [File.join(ndk.bin, "llvm-ar.exe"), File.join(ndk.bin, "llvm-ranlib.exe")], environment.values_at("AR", "RANLIB")
    assert_equal ".exe", environment.fetch("FLEDGE_EXEEXT")
  end

  def test_strip_is_a_link_to_llvm_strip_except_on_windows_where_not_every_account_may_make_one
    { "x86_64-linux" => ["strip", true], "x64-mingw-ucrt" => ["strip.exe", false] }.each do |host, (name, link)|
      FileUtils.rm_rf([@work, File.join(@dir, "ndk")])

      path = android_targets(stand_in_ndk(host)).fetch("x86_64").environment.fetch("PATH")

      strip = File.join(path.split(File::PATH_SEPARATOR).first, name)
      assert_equal "strips", File.binread(strip), host
      assert_equal link, File.symlink?(strip), host unless Gem.win_platform?
    end
  end

  # A make on the PATH comes first, and the NDK's is the one found when
  # there is none.
  def test_a_windows_computer_without_make_finds_the_ndks_after_everything_else_on_the_path
    ndk = stand_in_ndk("x64-mingw-ucrt")
    linux = stand_in_ndk("x86_64-linux", root: File.join(@dir, "linux-ndk"))

    last = android_targets(ndk).fetch("x86_64").environment.fetch("PATH").split(File::PATH_SEPARATOR).last

    assert_equal File.join(ndk.root, "prebuilt", "windows-x86_64", "bin"), last
    refute_includes android_targets(linux).fetch("x86_64").environment.fetch("PATH"), "prebuilt/windows"
  end

  # CMake on Windows otherwise writes a build for Microsoft's tools, which
  # take no toolchain file of the NDK's.
  def test_cmake_on_windows_writes_makefiles_as_elsewhere_unless_the_developer_names_a_generator
    kept = ENV.delete("CMAKE_GENERATOR")
    environment = -> (host) { android_targets(stand_in_ndk(host, root: File.join(@dir, host))).fetch("x86_64").environment }

    assert_equal "Unix Makefiles", environment.call("x64-mingw-ucrt")["CMAKE_GENERATOR"]
    assert_nil environment.call("x86_64-linux")["CMAKE_GENERATOR"]
    ENV["CMAKE_GENERATOR"] = "Ninja"
    assert_nil environment.call("x64-mingw-ucrt")["CMAKE_GENERATOR"]
  ensure
    ENV["CMAKE_GENERATOR"] = kept
  end

  # The NDK has one toolchain for both kinds of Mac, named for Intel's,
  # and a make of its own on Windows alone.
  def test_each_computers_toolchain_has_the_ndks_name_for_it
    ndk = -> (host) { Fledge::MobileExtensions::NDK.new("/ndk", host: Fledge::Platform.find(host)) }
    bins = %w[arm64-darwin x86_64-linux x64-mingw-ucrt].map { |host| ndk.call(host).bin }

    assert_equal %w[darwin-x86_64 linux-x86_64 windows-x86_64].map { |tag| "/ndk/toolchains/llvm/prebuilt/#{tag}/bin" }, bins
    assert_equal [nil, "/ndk/prebuilt/windows-x86_64/bin"], %w[x86_64-linux x64-mingw-ucrt].map { |host| ndk.call(host).make_folder }
  end

  def test_the_resource_folder_is_the_one_clang_prints_when_asked_for_it
    ndk = stand_in_ndk(Fledge::Platform.local.name)
    StandInProgram.write(ndk.tool("clang"), "abort unless ARGV == ['-print-resource-dir']\nputs '/ndk/lib/clang/21'\n")

    assert_equal "/ndk/lib/clang/21", ndk.resource_dir
  end

  def test_an_ndk_with_no_clang_says_to_install_the_ndk_again
    ndk = Fledge::MobileExtensions::NDK.new(File.join(@dir, "empty"), host: Fledge::Platform.local)

    error = assert_raises(Fledge::Error) { ndk.resource_dir }

    assert_includes error.message, "Install the Android NDK again: #{ndk.root} has no working clang."
  end

  # ANDROID_HOME and ANDROID_NDK_ROOT name Windows' folders with
  # backslashes, which a shell that make runs reads as escapes.
  def test_a_windows_computers_ndk_is_named_with_forward_slashes
    windows = Fledge::Platform.find("x64-mingw-ucrt")

    assert_equal "C:/Android/Sdk/ndk/30", Fledge::MobileExtensions::NDK.new("C:\\Android\\Sdk\\ndk\\30", host: windows).root
    assert_equal "/odd\\name", Fledge::MobileExtensions::NDK.new("/odd\\name", host: Fledge::Platform.find("x86_64-linux")).root
  end

  # Where Android Studio installs the SDK on Windows.
  def test_the_ndk_is_found_in_windows_default_sdk
    bin = File.join(@dir, "AppData", "Local", "Android", "Sdk", "ndk", "30.0.1", "toolchains", "llvm", "prebuilt", "windows-x86_64", "bin")
    FileUtils.mkdir_p(bin)
    places = Fledge::MobileExtensions::NDK::Places.new(home: @dir)

    found = Fledge::MobileExtensions::NDK.find(places, host: Fledge::Platform.find("x64-mingw-ucrt"))

    assert_equal bin, found.bin
  end

  # Windows renames no file that is open, and a project's runtime, the AAR
  # in it, is renamed into place.
  def test_the_aar_is_closed_once_unpacked
    ndk = stand_in_ndk("x86_64-linux")
    GC.disable
    Fledge::MobileExtensions::Targets.new(work: @work).call(stand_in_android_runtime, ndk)

    open = ObjectSpace.each_object(File).reject(&:closed?).map(&:path)

    assert_empty open.grep(/\.aar\z/)
  ensure
    GC.enable
  end

  def test_an_aar_that_reaches_outside_its_folder_is_refused
    tree = stand_in_android_runtime(members: { "jni/../../escaped" => "no" })

    assert_raises(Fledge::Error) { Fledge::MobileExtensions::Targets.new(work: @work).call(tree, stand_in_ndk("x86_64-linux")) }

    refute_path_exists File.join(@dir, "escaped")
  end
end
