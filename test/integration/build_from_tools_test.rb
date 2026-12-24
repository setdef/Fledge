# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/build_from"
require_relative "../support/fledge_folder"
require "open3"

# fledge build --from APP, through real streams, with the tools
# of the platform the app is for: on a Mac, plutil and codesign, which
# write and seal the new bundle; on Windows, the real Windows runtime's
# launchers. test/build_from_test.rb covers the rest with
# fake runtimes alone.
class BuildFromToolsTest < Minitest::Test
  include BuildFromHelpers

  # On macOS a windowed app is its bundle, which --from takes as APP too,
  # as it takes the bundle's folders that lead to the app folder, and the
  # new bundle is written and sealed again with the system's own
  # plutil and codesign.
  def test_on_macos_the_new_bundle_has_its_own_info_plist_and_seal
    skip "codesign and plutil are macOS's" unless RUBY_PLATFORM.include?("darwin")
    FakeRuntime.write(@runtimes, Fledge::Platform.find("arm64-darwin"), launcher: File.binread("/usr/bin/true"))
    from = built_player("kind windowed\nidentifier \"com.example.Player\"\ninstallers\n", host: "arm64-darwin-25")
    game("kind windowed\nidentifier \"com.example.Game\"\ninstallers\n")

    ["Player.app/Contents/Resources", "Player.app/Contents/MacOS", "Player.app"].each do |given|
      _, err, status = build("--from", File.join(from, given), "game", host: "arm64-darwin-25")

      assert_equal [0, ""], [status, err], given
    end

    bundle = File.join(@dir, "dist", "Game-arm64-darwin", "Game.app")
    assert_equal ["Game.app"], Dir.children(File.dirname(bundle))
    plist, = Open3.capture2("plutil", "-extract", "CFBundleIdentifier", "raw", "-o", "-", File.join(bundle, "Contents", "Info.plist"))
    assert_equal "com.example.Game\n", plist
    _, verify, = Open3.capture3("codesign", "--verify", "--deep", "--strict", "--verbose=2", bundle)
    assert_includes verify, "valid on disk"
    assert_path_exists File.join(bundle, "Contents", "Resources", "app", "vendor", "greeter", "lib", "greeter.rb")
  end

  # A console app built from a windowed one on macOS takes the bundle's
  # program, signed again ad hoc so that it carries no seal of the old
  # app's.
  def test_on_macos_a_console_app_from_a_bundle_carries_none_of_its_signature
    skip "codesign is macOS's" unless RUBY_PLATFORM.include?("darwin")
    FakeRuntime.write(@runtimes, Fledge::Platform.find("arm64-darwin"), launcher: File.binread("/usr/bin/true"))
    from = built_player("kind windowed\nidentifier \"com.example.Player\"\ninstallers\n", host: "arm64-darwin-25")
    game
    FileUtils.rm_f(File.join(@runtimes, FakeRuntime.archive_name(Fledge::Platform.find("arm64-darwin"))))

    _, err, status = build("--from", from, "game", host: "arm64-darwin-25")

    assert_equal [0, ""], [status, err]
    _, info, = Open3.capture3("codesign", "--display", "--verbose=2", File.join(@dir, "dist", "Game-arm64-darwin", "Game"))
    refute_includes info, "com.example.Player"
  end

  # On Windows the app has the runtime's launchers, and NSIS
  # only on an opt-in runtime (the build says it leaves NSIS out of this
  # one's), but not llvm-readobj, which reads compiled gems, and --from
  # builds none; with them, a Windows app is built from it with no runtime.
  def test_on_windows_an_app_with_build_tools_is_built_from_with_no_runtime
    skip "a Windows app is built on Windows, with the real runtime's launchers" unless Gem.win_platform? && FakeRuntime.windows
    host = Fledge::Platform.local.name
    left_out = "build-tools leaves NSIS out of the app's tools folder, since its makensis holds LZMA's compressor, which is under the CPL-1.0 and which only an app on " \
      "the opt-in runtime may contain. Without NSIS, fledge build --from this app writes no setup program. " \
      "To have NSIS in the app, write accept-additional-license-obligations { opt-in-components } in fledge.kdl.\n"
    fledge = Fledge::Assembly::FledgeTool.new(FledgeFolder.write(@dir))
    from = built_player("build-tools #true\n", host:, says: left_out, fledge:)
    assert_equal %w[fledge launcher.exe launcherw.exe], Dir.children(File.join(from, "tools")).sort
    # An app an earlier build of this release wrote has rcedit beside its
    # launchers, which --from has no use for.
    File.write(File.join(from, "tools", "rcedit.exe"), "MZ")
    game("kind windowed\nidentifier \"com.example.Game\"\ninstallers\n")

    _, err, status = build("--from", from, "game", host:, env: no_runtime)

    assert_equal [0, ""], [status, err]
    folder = File.join(@dir, "dist", "Game-#{host}")
    assert_path_exists File.join(folder, "Game.exe")
    refute_path_exists File.join(folder, "tools")
  end
end
