# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/runtime_builder"

# The parts of the mobile runtimes (ADR 110) that need no Xcode or NDK:
# their names and targets, their pins, their release assets, and what
# their embedding libraries export. CI's macOS and x86_64 Linux legs build
# the real ones, and run apps on them in the iOS Simulator and an Android
# emulator.
class MobileRuntimeTest < Minitest::Test
  def mobile(name)
    RuntimeBuilder.platform(name)
  end

  def test_ios_and_android_are_runtimes_of_two_targets_each
    assert_equal %w[ios android], RuntimeBuilder::Mobile::PLATFORMS.keys
    assert_equal %w[arm64-ios arm64-ios-simulator], mobile("ios").targets.map(&:name)
    assert_equal %w[aarch64-linux-android x86_64-linux-android], mobile("android").targets.map(&:name)
    assert_equal "ios", mobile("ios").to_s
    refute_predicate mobile("android"), :windows?
  end

  # What gives a developer the oldest Android an app runs on, each with
  # the pattern of its API level there.
  OLDEST_ANDROID = {
    "README.md" => /^\| Android \| 14 \(API (\d+)\) and later/,
    "docs/how-to/phones.md" => /Android 14 \(API (\d+)\) and later/,
    "docs/reference/platforms.md" => /Android 14 \(API (\d+)\) and later/,
    "docs/reference/fledge-kdl.md" => /takes the place of fledge's (\d+) here/,
    "lib/fledge/templates/android/fledge.gradle" => /^ *minSdk = (\d+)$/,
    "runtime/mobile/android/build.gradle" => /^ *minSdk = (\d+)$/,
  }.freeze

  # Android's installer holds an app to the minSdk of its Gradle project,
  # and Gradle holds that to the runtime's, so a page or a project that
  # gives another level misleads whoever builds or installs the app.
  def test_every_page_and_project_gives_the_oldest_android_a_runtime_runs_on
    given = OLDEST_ANDROID.to_h { |path, pattern| [path, File.read(File.join(RuntimeBuilder::ROOT, path))[pattern, 1]] }

    assert_equal OLDEST_ANDROID.transform_values { RuntimeBuilder::Mobile::ANDROID_API.to_s }, given
  end

  # iOS's CRuby reports arm64-darwin, as macOS's does, so a target named
  # after RUBY_PLATFORM would let Bundler pick a macOS gem that can never
  # load on a phone. RubyGems knows no iOS, and reads "ios" as an unknown
  # system, which no published gem names; Android's names are Ruby's own
  # RUBY_PLATFORM there, which RubyGems reads as Linux with Android's C
  # library, which no glibc or musl gem fits.
  def test_no_desktop_gem_fits_a_mobile_target
    desktop = %w[
      arm64-darwin
      arm64-darwin-23
      universal-darwin
      aarch64-linux
      aarch64-linux-gnu
      aarch64-linux-musl
      x86_64-linux
      x86_64-linux-musl
    ]
    %w[arm64-ios arm64-ios-simulator aarch64-linux-android x86_64-linux-android].each do |target|
      desktop.each { |name| refute Gem::Platform.new(name) === Gem::Platform.new(target), "#{name} fits #{target}" }
    end
    assert_equal %w[arm64 darwin], mobile("ios").targets.map(&:ruby_platform).uniq.first.split("-")
    assert_equal %w[aarch64 linux android], Gem::Platform.new("aarch64-linux-android").to_a
  end

  def test_each_target_names_the_toolchain_it_builds_with
    device, simulator = mobile("ios").targets
    assert_equal ["iphoneos", "arm64-apple-ios15.0", "ios-arm64"], [device.sdk, device.triple, device.slice]
    assert_equal ["iphonesimulator", "arm64-apple-ios15.0-simulator", "ios-arm64-simulator"], [simulator.sdk, simulator.triple, simulator.slice]
    arm, intel = mobile("android").targets
    assert_equal %w[arm64-v8a aarch64-linux-android], [arm.abi, arm.triple]
    assert_equal %w[x86_64 x86_64-linux-android], [intel.abi, intel.triple]
  end

  # Each mobile runtime builds on the system that has its tools: iOS on a
  # Mac, with Xcode, and Android on Linux, or a Mac, with the NDK.
  def test_each_mobile_runtime_builds_where_its_tools_run
    assert_equal %w[arm64-darwin], mobile("ios").hosts
    assert_equal %w[x86_64-linux arm64-darwin], mobile("android").hosts
    error = assert_raises(RuntimeError) { RuntimeBuilder.new(platform: mobile("ios"), host: Fledge::Platform.find("x86_64-linux")).call }
    assert_equal "ios runtimes build on arm64-darwin only; this is x86_64-linux", error.message
  end

  def test_every_mobile_input_is_pinned_by_sha256
    pins = RuntimeBuilder.new(platform: mobile("ios")).sources.fetch("mobile")

    %w[gradle xcodegen bundletool].each do |name|
      assert_match(%r{\Ahttps://}, pins.fetch(name).fetch("url"), name)
      assert_match(/\A\h{64}\z/, pins.fetch(name).fetch("sha256"), name)
    end
    assert_equal %w[arm64-darwin x86_64-linux], pins.fetch("ndk").fetch("hosts").keys.sort
  end

  # A mobile runtime ships no LGPL library, so its release carries the
  # runtime, its SBOM, and its NOTICES.
  def test_a_release_publishes_each_mobile_runtime_with_its_sbom_and_notices
    assets = RuntimeBuilder.release_assets(version: "1.2.3")

    %w[ios android].each do |name|
      assert_includes assets, "fledge-kit-1.2.3-#{name}.tar.gz"
      assert_includes assets, "fledge-runtime-1.2.3-#{name}.spdx.json"
      assert_includes assets, "fledge-runtime-1.2.3-#{name}-NOTICES.txt"
      refute_includes assets, "fledge-runtime-1.2.3-#{name}-lgpl-sources.tar.gz"
      assert_includes assets, "fledge-kit-1.2.3-#{name}-optin.tar.gz"
      assert_includes assets, "fledge-runtime-1.2.3-#{name}-optin.spdx.json"
      assert_includes assets, "fledge-runtime-1.2.3-#{name}-optin-NOTICES.txt"
    end
    ios = {
      runtime: "fledge-runtime-1.2.3-ios.tar.gz",
      sbom: "fledge-runtime-1.2.3-ios.spdx.json",
      notices: "fledge-runtime-1.2.3-ios-NOTICES.txt",
      kit: "fledge-kit-1.2.3-ios.tar.gz",
    }
    assert_equal ios, RuntimeBuilder.new(platform: mobile("ios")).assets(version: "1.2.3")
  end

  # libfledgeruby.so, which links Outfit's libruby.so, exports only what a
  # host calls: the embedding API's functions, the JNI functions Java finds
  # by name, and the ruby program's main function, so that none of
  # Fledge's other names can clash with an app's or its libraries'.
  def test_libfledgeruby_exports_only_the_embedding_api_and_what_java_and_the_ruby_program_call
    exports = File.read(RuntimeBuilder::Android::EXPORTS)[/global:(.*?)local:/m, 1].scan(/[\w*]+(?=;)/)
    api = File.read(File.join(RuntimeBuilder::Mobile::MOBILE, "fledge_ruby.h")).scan(/^int (fledge_ruby_\w+)\(/).flatten
    native = File.read(File.join(RuntimeBuilder::Mobile::MOBILE, "android.c")).scan(/^JNIEXPORT jint JNICALL (Java_\w+)\(/).flatten.uniq

    assert_equal %w[fledge_ruby_forward_output fledge_ruby_run fledge_ruby_run_app], api.sort
    assert_equal [*api, "fledge_ruby_program_main", "Java_org_setdef_fledge_FledgeRuby_*"].sort, exports.sort
    assert_equal [], native.grep_v(/\AJava_org_setdef_fledge_FledgeRuby_/), "each JNI function is one of FledgeRuby's"
    assert_equal "int fledge_ruby_program_main(int argc, char **argv);", File.read(File.join(RuntimeBuilder::Mobile::MOBILE, "mobile.h"))[/^int fledge_ruby_program_main\(.*$/]
  end

  # FledgeRuby.framework, which links Outfit's OutfittedRuby.framework,
  # exports only what a host calls, the embedding API's functions, so that
  # none of Fledge's other names can clash with an app's or its
  # libraries'.
  def test_fledgeruby_framework_exports_only_the_embedding_api
    exports = File.readlines(RuntimeBuilder::IOS::EXPORTS, chomp: true).grep_v(/\A#/)
    api = File.read(File.join(RuntimeBuilder::Mobile::MOBILE, "fledge_ruby.h")).scan(/^int (fledge_ruby_\w+)\(/).flatten

    assert_equal api.map { |name| "_#{name}" }.sort, exports.sort
  end

  def test_platform_finds_desktop_and_mobile_runtimes_by_name
    assert_equal Fledge::Platform.find("x86_64-linux"), RuntimeBuilder.platform("x86_64-linux")
    assert_equal "android", RuntimeBuilder.platform("android").name
    assert_raises(Fledge::UsageError) { RuntimeBuilder.platform("arm64-ios") }
  end

  # The phone runtimes' statuses are frozen for 1.x, and
  # are sysexits' values as the desktop launcher's are.
  def test_the_phone_runtimes_statuses_are_the_launchers
    root = File.expand_path("..", __dir__)
    phone = File.read(File.join(root, "runtime", "mobile", "fledge_ruby.h"))
    launcher = File.read(File.join(root, "runtime", "launcher", "launcher.h"))
    values = -> (text, name) { Integer(text[/\b#{name} = (\d+)/, 1]) }

    assert_equal [66, 70], [values.call(phone, "FLEDGE_RUBY_NO_APP"), values.call(phone, "FLEDGE_RUBY_SOFTWARE")]
    assert_equal [66, 70], [values.call(launcher, "FLEDGE_EXIT_NO_APP"), values.call(launcher, "FLEDGE_EXIT_SOFTWARE")]
  end
end
