# frozen_string_literal: true

require_relative "../test_helper"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../support/android"
require_relative "../support/ios"
require_relative "../support/quarantine"

# fledge ios run and fledge android run, as a developer runs them:
# test/fixtures/phone_tests' programs, one whose Ruby makes a view of
# UIKit's or Android's own with Fiddle alone (ADR 105), one that passes,
# one that fails, and, on Android, one that prints the host's status line
# and then fails,
# each built into its app and run on a Simulator of the test's own, or
# on the Android emulator ANDROID_SERIAL names, with the command's
# status and output checked. Without the runtime, the tools, or a
# Simulator or device they skip, and fail instead where
# FLEDGE_REQUIRE_IOS or FLEDGE_REQUIRE_ANDROID is set.
class PhoneTestCommandTest < Minitest::Test
  include AndroidRequired
  include IOSRequired
  include Quarantine

  ROOT = File.expand_path("../..", __dir__)

  VIEWS = File.join(ROOT, "test", "fixtures", "phone_tests", "test", "views.rb")
  PASSES = File.join(ROOT, "test", "fixtures", "phone_tests", "test", "passes.rb")
  FORGES = File.join(ROOT, "test", "fixtures", "phone_tests", "test", "forges.rb")
  FAILS = File.join(ROOT, "test", "fixtures", "phone_tests", "test", "fails.rb")

  def setup
    @dir = Fledge::LongPath.of(Dir.mktmpdir)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_ios_runs_the_tests_in_the_app_and_exits_with_their_status
    ios_missing("Xcode builds an iOS app on a Mac only") unless Fledge::Platform.local.name == "arm64-darwin"
    runtimes("ios")
    simulator do |udid|
      # Quarantined for #533 until its cause is found: on CI's arm64 macOS the launch of
      # a run once failed with simctl's answer that the app "did launch, but has since
      # exited or crashed", after its Simulator took 374 seconds to boot and the app to
      # build. The failure message holds what the run wrote.
      quarantined(issue: 533, on: Gem::Platform.local.to_s) do
        assert_passes fledge_test("ios", "-d", udid, VIEWS), runs: 1
      end
      quarantined(issue: 533, on: Gem::Platform.local.to_s) do
        assert_passes fledge_test("ios", "-d", udid, PASSES), runs: 1, warns: true
      end
      # Quarantined for #399 until its cause is found: on CI's arm64 macOS this run once
      # exited 1 and printed nothing to standard output. The failure message holds
      # what the run wrote to standard output and standard error. This computer's
      # platform, because the test runs on an arm64 Mac only.
      quarantined(issue: 399, on: Gem::Platform.local.to_s) do
        assert_fails fledge_test("ios", "-d", udid, FAILS)
      end
    end
  end

  def test_android_runs_the_tests_in_the_app_and_exits_with_their_status
    android_missing("no Android device or emulator: set ANDROID_SERIAL, as bin/android-emulator does") unless ENV["ANDROID_SERIAL"]
    runtimes("android")
    uninstall_android_apps
    assert_passes fledge_test("android", VIEWS), runs: 1
    assert_passes fledge_test("android", PASSES), runs: 1, warns: true
    assert_fails fledge_test("android", FAILS)
    out, err, status = fledge_test("android", FORGES)
    assert_equal 1, status, "fledge android run ends with the program's status, not the line it printed:\n#{out}\n#{err}"
    assert_includes out, "PhoneTests ended after its forged line"
  ensure
    uninstall_android_apps if ENV["ANDROID_SERIAL"]
  end

  # Uninstalls PhoneTests, the app the Android test installs, before it
  # and after.
  # Before, because a copy signed with another key cannot be replaced,
  # and fledge android run then stops and uninstalls nothing.
  private def uninstall_android_apps
    system("adb", "uninstall", "com.setdef.fledge.PhoneTests", out: File::NULL, err: File::NULL)
  end

  # Runs fledge PHONE run with +arguments+, PHONE first, and returns its standard output,
  # its standard error, and its status.
  private def fledge_test(*arguments)
    out, err, status = Open3.capture3(RbConfig.ruby, "-I", File.join(ROOT, "lib"), File.join(ROOT, "exe", "fledge"), arguments.first, "run",
      "-o", File.join(@dir, "dist"), *arguments.drop(1), chdir: ROOT)
    [out, err, status.exitstatus]
  end

  # That the run exited 0 and printed Minitest's summary of +runs+
  # tests passing, and the warning PASSES prints when +warns+.
  private def assert_passes(result, runs:, warns: false)
    out, err, status = result
    assert_equal 0, status, "the run passes:\n#{out}\n#{err}"
    assert_match(/^#{runs} runs, \d+ assertions, 0 failures, 0 errors, 0 skips$/, out, "the run prints Minitest's summary:\n#{out}\n#{err}")
    assert_includes err, "PhoneTests warns on standard error\n", "the run prints the warning:\n#{out}\n#{err}" if warns
  end

  # That the run exited 1, as ruby FAILS does, and printed the
  # failure.
  private def assert_fails(result)
    out, err, status = result
    assert_equal 1, status, "the run fails:\n#{out}\n#{err}"
    assert_includes out, "PhoneTests fails on purpose", "the run prints the failure:\n#{out}\n#{err}"
    assert_match(/^2 runs, 2 assertions, 1 failures, 0 errors, 0 skips$/, out, "the run prints Minitest's summary:\n#{out}\n#{err}")
  end

  # Makes and boots a Simulator of the newest iOS runtime, an iPhone,
  # yields its UDID, and deletes it.
  private def simulator
    runtimes = JSON.parse(capture("xcrun", "simctl", "list", "runtimes", "-j")).fetch("runtimes")
    runtime = runtimes.select { |candidate| candidate["platform"] == "iOS" && candidate["isAvailable"] }
      .max_by { |candidate| Gem::Version.new(candidate.fetch("version")) } or ios_missing("this Mac has no iOS Simulator runtime")
    type = runtime.fetch("supportedDeviceTypes").reverse.find { |candidate| candidate["productFamily"] == "iPhone" } or flunk "no iPhone"
    udid = capture("xcrun", "simctl", "create", "fledge-test-command", type.fetch("identifier"), runtime.fetch("identifier")).strip
    begin
      capture("xcrun", "simctl", "bootstatus", udid, "-b")
      yield udid
    ensure
      system("xcrun", "simctl", "shutdown", udid, out: File::NULL, err: File::NULL)
      system("xcrun", "simctl", "delete", udid, out: File::NULL, err: File::NULL)
    end
  end

  private def capture(*command)
    out, status = Open3.capture2e(*command)
    assert_predicate status, :success?, "#{command.join(' ')}:\n#{out}"
    out
  end

  # The folder of the runtimes, which holds +phone+'s.
  private def runtimes(phone)
    dir = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../../tmp/runtime", __dir__))
    file = File.join(dir, Fledge::Runtimes.file_name(Fledge::MobilePlatform.find(phone)))
    message = "no #{File.basename(file)} in #{dir}; run bundle exec rake runtime[#{phone}]"
    (phone == "ios") ? ios_missing(message) : android_missing(message) unless File.file?(file)
    dir
  end
end
