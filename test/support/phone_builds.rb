# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "unpacked_runtimes"

# What the integration tests of phones' extension builds
# (test/integration/mobile_extensions_build_test.rb and
# test/integration/mobile_extensions_project_test.rb) share: a folder of
# each test's own, the phones, and the built runtimes they need. The class
# that includes it also includes AndroidRequired and IOSRequired
# (test/support/android.rb, test/support/ios.rb), which say what a test
# does without them.
module PhoneBuilds
  # The folder by its long names, as Dir.glob names what it finds in it
  # (Fledge::LongPath), where Windows' TMP names it by an 8.3 name.
  def setup
    @dir = Fledge::LongPath.of(Dir.mktmpdir)
  end

  # A test that read a runtime from the tree the tests share fails if it
  # changed that tree (UnpackedRuntimes).
  def teardown
    @names&.close
    FileUtils.rm_rf(@dir)
    changed = (@shared || []).flat_map(&:changes)
    assert_empty changed, "this test changed the runtime that the tests share"
  end

  # The names with no space in them this test's builds give folders.
  def names
    @names ||= Fledge::MobileExtensions::SpacelessNames.new(host: Fledge::Platform.local)
  end

  # Yields with +folder+ as this process's temporary folder.
  def with_temporary_folder(folder)
    kept = ENV.to_h.slice("TMPDIR", "TEMP", "TMP")
    ENV.update("TMPDIR" => folder, "TEMP" => folder, "TMP" => folder)
    yield
  ensure
    ENV.update("TMPDIR" => kept["TMPDIR"], "TEMP" => kept["TEMP"], "TMP" => kept["TMP"]) if kept
  end

  # A folder with a space in its name, in the test's own.
  def spaced_folder
    File.join(@dir, "Jane Doe").tap { |folder| FileUtils.mkdir_p(folder) }
  end

  # Makes +link+ lead to the folder +target+, as this computer makes a
  # link with no right beyond its user's: a junction on Windows.
  def link_folder(target, link)
    if Gem.win_platform?
      Fledge::MobileExtensions::SpacelessNames.junction(target, link)
    else
      File.symlink(target, link)
    end
  end

  def ios = Fledge::MobilePlatform.find("ios")
  def android = Fledge::MobilePlatform.find("android")

  # Where this computer's environment says to look for an NDK.
  def self.ndk_places
    Fledge::MobileExtensions::NDK::Places.new(folder: ENV["ANDROID_NDK_ROOT"], variable: "ANDROID_NDK_ROOT",
      sdks: [ENV["ANDROID_HOME"], ENV["ANDROID_SDK_ROOT"]].compact)
  end

  # The NDK where this computer has one; the test skips without it
  # (AndroidRequired).
  def android_ndk
    Fledge::MobileExtensions::NDK.find(PhoneBuilds.ndk_places, host: Fledge::Platform.local)
  rescue Fledge::Error => e
    android_missing(e.message)
  end

  # Skips for want of what a test of the phone +name+ needs, or fails
  # where FLEDGE_REQUIRE_ANDROID or FLEDGE_REQUIRE_IOS asks
  # (AndroidRequired, IOSRequired).
  def missing(name, message)
    (name == "android") ? android_missing(message) : ios_missing(message)
  end

  def real_runtimes(name)
    missing(name, "Xcode builds the iOS slices on a Mac only") unless Fledge::Platform.local.name == "arm64-darwin" || name != "ios"
    dir = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../../tmp/runtime", __dir__))
    phone = File.join(dir, Fledge::Runtimes.file_name(Fledge::MobilePlatform.find(name)))
    missing(name, "no #{File.basename(phone)} in #{dir}; run bundle exec rake runtime[#{name}]") unless File.file?(phone)
    dir
  end
end
