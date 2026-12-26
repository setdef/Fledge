# frozen_string_literal: true

require_relative "test_helper"

class PlatformTest < Minitest::Test
  def test_names_are_the_rubygems_platforms_fledge_has_runtimes_for
    assert_equal %w[arm64-darwin x86_64-linux aarch64-linux x86_64-linux-musl aarch64-linux-musl x64-mingw-ucrt aarch64-mingw-ucrt], Fledge::Platform.names
    assert_predicate Fledge::Platform.names, :frozen?
  end

  def test_find_returns_a_known_platform
    Fledge::Platform.names.each do |name|
      platform = Fledge::Platform.find(name)

      assert_equal name, platform.name
      assert_equal name, platform.to_s
    end
  end

  def test_find_refuses_an_unknown_platform_and_lists_the_known_ones
    error = assert_raises(Fledge::Error) { Fledge::Platform.find("x64-mingw32") }

    assert_equal "'x64-mingw32' is not a platform Fledge has runtimes for. " \
      "Platforms: arm64-darwin, x86_64-linux, aarch64-linux, x86_64-linux-musl, aarch64-linux-musl, x64-mingw-ucrt, aarch64-mingw-ucrt.", error.message
  end

  def test_local_drops_the_darwin_version
    assert_equal "arm64-darwin", Fledge::Platform.local(Gem::Platform.new("arm64-darwin-25")).name
    assert_equal "arm64-darwin", Fledge::Platform.local(Gem::Platform.new("arm64-darwin-23")).name
  end

  def test_local_maps_glibc_linux
    assert_equal "x86_64-linux", Fledge::Platform.local(Gem::Platform.new("x86_64-linux")).name
    assert_equal "aarch64-linux", Fledge::Platform.local(Gem::Platform.new("aarch64-linux")).name
    assert_equal "x86_64-linux", Fledge::Platform.local(Gem::Platform.new("x86_64-linux-gnu")).name
  end

  # RubyInstaller's Ruby reports exactly the target's name, on x64 and
  # on ARM64.
  def test_local_maps_windows_with_the_ucrt
    assert_equal "x64-mingw-ucrt", Fledge::Platform.local(Gem::Platform.new("x64-mingw-ucrt")).name
    assert_equal "aarch64-mingw-ucrt", Fledge::Platform.local(Gem::Platform.new("aarch64-mingw-ucrt")).name
    assert_predicate Fledge::Platform.find("aarch64-mingw-ucrt"), :windows?
  end

  # A Linux with musl, such as Alpine, names its C library, and its apps
  # are its own platform's.
  def test_local_maps_musl_linux_on_each_processor
    assert_equal "x86_64-linux-musl", Fledge::Platform.local(Gem::Platform.new("x86_64-linux-musl")).name
    assert_equal "aarch64-linux-musl", Fledge::Platform.local(Gem::Platform.new("aarch64-linux-musl")).name
  end

  def test_only_a_linux_platform_with_musl_is_musl
    assert_predicate Fledge::Platform.find("x86_64-linux-musl"), :musl?
    assert_predicate Fledge::Platform.find("aarch64-linux-musl"), :musl?
    (Fledge::Platform.names - %w[x86_64-linux-musl aarch64-linux-musl]).each { |name| refute_predicate Fledge::Platform.find(name), :musl? }
  end

  def test_local_refuses_platforms_without_runtimes
    %w[x86_64-darwin-23 arm-linux-musleabihf x64-mingw32 x86-mingw-ucrt].each do |name|
      error = assert_raises(Fledge::Error) { Fledge::Platform.local(Gem::Platform.new(name)) }

      assert_includes error.message, "Fledge has no runtime for this computer's platform (#{Gem::Platform.new(name)})"
      assert_includes error.message,
        "Build on one it has: arm64-darwin, x86_64-linux, aarch64-linux, x86_64-linux-musl, aarch64-linux-musl, x64-mingw-ucrt, aarch64-mingw-ucrt."
    end
  end

  def test_local_defaults_to_this_computer
    expected = Fledge::Platform.local(Gem::Platform.local)
    assert_equal expected, Fledge::Platform.local
  rescue Fledge::Error
    assert_raises(Fledge::Error) { Fledge::Platform.local }
  end

  def test_unix_platforms_ship_tar_gz_and_unadorned_executables
    %w[arm64-darwin x86_64-linux aarch64-linux x86_64-linux-musl aarch64-linux-musl].each do |name|
      platform = Fledge::Platform.find(name)

      refute_predicate platform, :windows?
      assert_equal ".tar.gz", platform.archive_extension
      assert_equal "hello", platform.executable("hello")
    end
  end

  # People on Windows double-click a .zip; Explorer opens one without
  # any other tool, and runs only files named .exe.
  def test_windows_ships_a_zip_and_an_exe
    platform = Fledge::Platform.find("x64-mingw-ucrt")

    assert_predicate platform, :windows?
    assert_equal ".zip", platform.archive_extension
    assert_equal "hello.exe", platform.executable("hello")
    assert_equal "héllo wörld.exe", platform.executable("héllo wörld")
  end

  # A runtime keeps its Ruby at bin/ruby, and at ruby\\bin\\ruby.exe on
  # Windows, whose launchers are at the runtime's top.
  def test_a_runtimes_ruby_is_under_a_folder_of_its_own_on_windows
    assert_equal "runtime/bin/ruby", Fledge::Platform.find("arm64-darwin").runtime_ruby("runtime")
    assert_equal "runtime/ruby/bin/ruby.exe", Fledge::Platform.find("x64-mingw-ucrt").runtime_ruby("runtime")
  end

  def test_lockfile_names_are_what_a_gemfile_lock_calls_each_platform
    assert_equal %w[x86_64-linux x86_64-linux-gnu], Fledge::Platform.find("x86_64-linux").lockfile_names
    assert_equal %w[aarch64-linux aarch64-linux-gnu], Fledge::Platform.find("aarch64-linux").lockfile_names
    assert_equal %w[arm64-darwin], Fledge::Platform.find("arm64-darwin").lockfile_names
    assert_equal %w[x64-mingw-ucrt], Fledge::Platform.find("x64-mingw-ucrt").lockfile_names
    assert_equal %w[x86_64-linux-musl], Fledge::Platform.find("x86_64-linux-musl").lockfile_names
    assert_equal %w[aarch64-linux-musl], Fledge::Platform.find("aarch64-linux-musl").lockfile_names
  end

  # Compiling a gem needs the operating system's name for the libraries
  # it provides, and on macOS the oldest version the runtime runs on,
  # which a compiled extension may not raise.
  def test_each_platform_names_its_os_and_its_oldest_macos
    {
      "arm64-darwin" => ["darwin", "26.0"],
      "x86_64-linux" => ["linux", nil],
      "aarch64-linux" => ["linux", nil],
      "x86_64-linux-musl" => ["linux", nil],
      "x64-mingw-ucrt" => ["windows", nil],
    }.each do |name, (os, macos)|
      platform = Fledge::Platform.find(name)

      assert_equal os, platform.os, name
      if macos
        assert_equal macos, platform.macos_minimum
      else
        assert_nil platform.macos_minimum, name
      end
      [true, false].each { |opt_in| assert_nil platform.linux_floor(opt_in:), name } unless os == "linux"
    end
  end

  # The floor is a fact of the platform and of which of its runtimes the
  # app is built on: glibc 2.28's start code for ARM64 has no linking
  # exception, so only ARM64's opt-in runtime may contain it.
  def test_each_linux_runtime_has_a_floor
    floors = %w[x86_64-linux aarch64-linux].to_h do |name|
      [name, [false, true].map { |opt_in| Fledge::Platform.find(name).linux_floor(opt_in:).glibc }]
    end

    assert_equal({ "x86_64-linux" => %w[2.28 2.28], "aarch64-linux" => %w[2.39 2.28] }, floors)
    assert_equal({ "GLIBCXX" => "3.4.24", "CXXABI" => "1.3.11" }, Fledge::Platform.find("x86_64-linux").linux_floor(opt_in: false).libstdcxx)
    assert_equal({ "GLIBCXX" => "3.4.33", "CXXABI" => "1.3.15" }, Fledge::Platform.find("aarch64-linux").linux_floor(opt_in: false).libstdcxx)
    %w[x86_64-linux-musl aarch64-linux-musl].product([true, false]).each { |name, opt_in| assert_nil Fledge::Platform.find(name).linux_floor(opt_in:) }
  end

  def test_each_platform_names_the_system_whose_libraries_a_gem_may_assume
    assert_equal "linux", Fledge::Platform.find("aarch64-linux").libraries
    assert_equal "linux-musl", Fledge::Platform.find("x86_64-linux-musl").libraries
    assert_equal "windows", Fledge::Platform.find("x64-mingw-ucrt").libraries
  end

  # x64 and ARM64 Windows have different DLLs in System32.
  def test_arm64_windows_has_its_own_libraries
    assert_equal "windows-arm64", Fledge::Platform.find("aarch64-mingw-ucrt").libraries
    assert_equal "windows", Fledge::Platform.find("aarch64-mingw-ucrt").os
  end

  # Each platform's processor, by one name whatever RubyGems calls it.
  def test_each_platform_names_its_processor
    assert_equal %w[aarch64 x86_64 aarch64 x86_64 aarch64 x86_64 aarch64], Fledge::Platform.names.map { |name| Fledge::Platform.find(name).cpu }
  end

  def test_an_app_may_need_a_newer_macos_than_the_runtimes
    mac = Fledge::Platform.find("arm64-darwin")
    needing = mac.needing_macos("27.2")

    assert_equal ["27.2", "27.2", "arm64-darwin"], [needing.macos_minimum, needing.macos_required, needing.to_s]
    [mac.needing_macos(nil), mac.needing_macos(Fledge::Platform::MACOS_MINIMUM), mac.needing_macos("15.0")].each do |same|
      assert_nil same.macos_required
    end
    linux = Fledge::Platform.find("x86_64-linux")
    assert_nil linux.needing_macos("27.0").macos_required
    assert_equal %w[27.0 27.0.1 27.0], %w[27.0.0 27.0.1 27.0].map { |version| mac.needing_macos(version).macos_minimum }
  end

  # Whether a build is for this computer is asked by comparing platforms,
  # and the macOS an app needs doesn't change the answer.
  def test_a_platform_is_the_one_of_its_name_whatever_macos_an_app_needs
    mac = Fledge::Platform.find("arm64-darwin")
    needing = mac.needing_macos("27.0")

    assert_equal mac, needing
    assert_operator mac, :eql?, needing
    assert_equal 1, { mac => 1 }[needing]
    refute_equal mac, Fledge::Platform.find("aarch64-linux")
    refute_equal mac, "arm64-darwin"
  end
end
