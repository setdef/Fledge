# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/recorded_commands"

# Fledge::MobileProject::IOSFrameworks: how an iOS app's XCFrameworks are
# laid out for each slice, what each framework's Info.plist says, and
# which of Xcode's tools pack them, from commands recorded in place of
# Xcode's (test/support/recorded_commands.rb). The XCFrameworks Xcode's
# tools make are test/integration/mobile_extensions_build_test.rb's.
class IOSFrameworksTest < Minitest::Test
  include RecordedCommands

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # The link is relative, so it reaches the framework from wherever the
  # bundle is: up out of fledge/ and each folder of the path, then into
  # Frameworks/. Both paths are expanded, since on Windows an expanded
  # path begins with the drive's letter.
  def test_a_link_leads_from_its_path_in_the_ruby_root_to_the_frameworks_binary
    target = Fledge::MobileProject::IOSFrameworks.target("lib/ruby/gems/4.1.0+5/gems/thing-1.0.0/ext/libthing.bundle", "fledgeffi.thing")

    assert_equal "../../../../../../../../Frameworks/fledgeffi.thing.framework/fledgeffi.thing", target
    assert_equal File.expand_path("/App.app/Frameworks/fledgeffi.thing.framework/fledgeffi.thing"),
      File.expand_path(target, "/App.app/fledge/lib/ruby/gems/4.1.0+5/gems/thing-1.0.0/ext")
  end

  # Each slice's framework names its own platform, and the app's
  # identifier, version, and minimum iOS.
  def test_a_frameworks_info_plist_names_its_binary_platform_and_the_apps_identity
    info = Fledge::MobileProject::IOSFrameworks.info("fledgeffi.thing", identifier: "com.example.Hello", version: "1.2.3",
      platform: "iPhoneSimulator")

    assert_equal({
      "CFBundleDevelopmentRegion" => "en",
      "CFBundleExecutable" => "fledgeffi.thing",
      "CFBundleIdentifier" => "com.example.Hello.fledgeffi.thing",
      "CFBundleInfoDictionaryVersion" => "6.0",
      "CFBundleName" => "fledgeffi.thing",
      "CFBundlePackageType" => "FMWK",
      "CFBundleShortVersionString" => "1.2.3",
      "CFBundleSupportedPlatforms" => ["iPhoneSimulator"],
      "CFBundleVersion" => "1.2.3",
      "MinimumOSVersion" => "15.0",
    }, info)
  end

  # Each framework is laid out for every slice, and the tools that finish
  # them start once for all of the frameworks: one search for
  # install_name_tool, an edit of each binary, one plutil for every
  # Info.plist, and one xcodebuild for each XCFramework that has no index.
  def test_the_frameworks_of_an_app_are_finished_by_one_run_of_each_tool
    project = File.join(@dir, "project")
    manifest = File.join(@dir, "privacy.xcprivacy")
    File.write(manifest, "<privacy/>")
    laid = {}
    answer = proc do |*command|
      next "" unless command.first == "xcodebuild"

      command.each_cons(2).select { |flag, _| flag == "-framework" }.each do |_, folder|
        laid[folder] = Dir.children(folder).sort.to_h { |file| [file, File.read(File.join(folder, file))] }
      end
      ""
    end

    recorded = recording_commands(read: "/Xcode/install_name_tool", answer:) do
      Fledge::MobileProject::IOSFrameworks.xcframeworks(project, [xcframework("a"), xcframework("b", manifest)], identifier: "com.example.Hello",
        version: "1.0.0")
    end

    assert_equal [%w[xcrun --find install_name_tool]], recorded.reads
    edits, others = recorded.runs.partition { |command| command.first == "/Xcode/install_name_tool" }
    plutils, xcodebuilds = others.partition { |command| command.first == "plutil" }
    assert_equal [["/Xcode/install_name_tool", "-id"]] * 4, edits.map { |command| command.first(2) }
    assert_equal laid.keys.map { |folder| [File.join(folder, File.basename(folder, ".framework")), "@rpath/#{File.basename(folder)}/#{File.basename(folder, '.framework')}"] }.sort,
      edits.map { |command| command.last(2).reverse }.sort
    assert_equal 1, plutils.size
    assert_equal laid.keys.map { |folder| File.join(folder, "Info.plist") }.sort, plutils.first.drop(3).sort
    assert_equal [%w[plutil -convert xml1]], plutils.map { |command| command.first(3) }
    assert_equal %w[a b], xcodebuilds.map { |command| File.basename(command.last, ".xcframework").delete_prefix("fledge.") }.sort
    assert_equal [File.join(project, "Frameworks")], xcodebuilds.map { |command| File.dirname(command.last) }.uniq
    assert_equal 4, laid.size
    laid.each do |folder, files|
      name = File.basename(folder, ".framework")
      assert_equal "#{name.delete_prefix('fledge.')} #{File.basename(File.dirname(folder))}", files.fetch(name), folder
      assert_equal "com.example.Hello.#{name}", JSON.parse(files.fetch("Info.plist")).fetch("CFBundleIdentifier"), folder
    end
    manifests = laid.select { |folder, files| files.key?("PrivacyInfo.xcprivacy") }.keys.map { |folder| folder.split("/").last(2) }
    assert_equal [%w[ios-arm64 fledge.b.framework]], manifests
  end

  # Each slice's framework is laid out apart from the project, and
  # xcodebuild packs the slices into the project's XCFramework, its Info.plist
  # naming the platform of the slice; a computer without xcodebuild is told
  # to install Xcode.
  def test_xcodebuild_packs_the_slices_laid_out_apart_from_the_project
    project = File.join(@dir, "project")
    platforms = {}
    answer = proc do |*command|
      command.each_cons(2).select { |flag, _| flag == "-framework" }.each do |_, folder|
        platforms[folder] = JSON.parse(File.read(File.join(folder, "Info.plist"))).fetch("CFBundleSupportedPlatforms")
      end
      ""
    end

    recorded = recording_commands(read: "/Xcode/install_name_tool", answer:) do
      Fledge::MobileProject::IOSFrameworks.xcframeworks(project, [xcframework("a")], identifier: "com.example.Hello", version: "1.0.0")
    end

    xcodebuild = recorded.runs.find { |command| command.first == "xcodebuild" }
    device, simulator = platforms.keys
    assert_equal [
      "xcodebuild",
      "-create-xcframework",
      "-framework",
      device,
      "-framework",
      simulator,
      "-output",
      File.join(project, "Frameworks", "fledge.a.xcframework"),
], xcodebuild
    assert_equal({ device => ["iPhoneOS"], simulator => ["iPhoneSimulator"] }, platforms)
    assert_equal %w[ios-arm64 ios-arm64-simulator], platforms.keys.map { |folder| File.basename(File.dirname(folder)) }
    refute platforms.keys.any? { |folder| folder.start_with?(project) }, "the slices are laid out apart from the project"
    assert_equal Fledge::Xcode::INSTALL, recorded.hints.fetch(xcodebuild)
  end

  # A framework the runtime's build indexed is written in its XCFramework
  # in the project, with the index as the XCFramework's Info.plist, and
  # Xcode's tool isn't started to make one.
  def test_a_framework_with_an_index_is_written_in_place_beside_the_index
    project = File.join(@dir, "project")
    index = File.join(@dir, "index.plist")
    File.write(index, "<plist/>")

    recorded = recording_commands(read: "/Xcode/install_name_tool") do
      Fledge::MobileProject::IOSFrameworks.xcframeworks(project, [xcframework("a").with(index:)], identifier: "com.example.Hello", version: "1.0.0")
    end

    xcframework = File.join(project, "Frameworks", "fledge.a.xcframework")
    assert_equal "<plist/>", File.read(File.join(xcframework, "Info.plist"))
    assert_equal "a ios-arm64", File.read(File.join(xcframework, "ios-arm64", "fledge.a.framework", "fledge.a"))
    assert_equal %w[/Xcode/install_name_tool plutil], recorded.runs.map(&:first).uniq.sort
  end

  # A tool that fails names the framework it was finishing.
  def test_a_failed_install_name_names_its_framework
    answer = proc do |*command|
      raise Fledge::Error, "install_name_tool failed (exit 1):\nno room" if command.last.end_with?("/ios-arm64/fledge.b.framework/fledge.b")

      ""
    end

    error = assert_raises(Fledge::Error) do
      recording_commands(read: "/Xcode/install_name_tool", answer:) do
        Fledge::MobileProject::IOSFrameworks.xcframeworks(File.join(@dir, "project"), [xcframework("a"), xcframework("b")],
          identifier: "com.example.Hello", version: "1.0.0")
      end
    end

    assert_equal "fledge.b: install_name_tool failed (exit 1):\nno room", error.message
  end

  # A pack waits until a second has started, up to five seconds: packed
  # one after another, the first would wait out its limit. Xcode's tool
  # takes about a second to start, and the iOS runtime's build packs 98.
  def test_xcodebuild_packs_several_xcframeworks_at_a_time
    started = []
    waited = 0.0
    lock = Mutex.new
    together = Thread::ConditionVariable.new
    answer = proc do |*command|
      next "" unless command.first == "xcodebuild"

      lock.synchronize do
        began = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        started << began
        together.broadcast
        together.wait(lock, 5) while started.size < 2 && Process.clock_gettime(Process::CLOCK_MONOTONIC) - began < 5
        waited += Process.clock_gettime(Process::CLOCK_MONOTONIC) - began
      end
      ""
    end

    recording_commands(read: "/Xcode/install_name_tool", answer:) do
      Fledge::MobileProject::IOSFrameworks.xcframeworks(File.join(@dir, "project"), %w[a b c d].map { |name| xcframework(name) },
        identifier: "com.example.Hello", version: "1.0.0")
    end

    assert_equal 4, started.size
    assert_operator waited, :<, 5, "no two packs were running at once"
  end

  def test_a_failed_pack_names_its_framework
    answer = proc do |*command|
      raise Fledge::Error, "xcodebuild failed (exit 70):\nno slices" if command.first == "xcodebuild" && command.last.end_with?("fledge.b.xcframework")

      ""
    end

    error = assert_raises(Fledge::Error) do
      recording_commands(read: "/Xcode/install_name_tool", answer:) do
        Fledge::MobileProject::IOSFrameworks.xcframeworks(File.join(@dir, "project"), [xcframework("a"), xcframework("b")],
          identifier: "com.example.Hello", version: "1.0.0")
      end
    end

    assert_equal "fledge.b: xcodebuild failed (exit 70):\nno slices", error.message
  end

  # Nothing is started for an app with no frameworks.
  def test_no_framework_starts_no_tool
    recorded = recording_commands { Fledge::MobileProject::IOSFrameworks.xcframeworks(@dir, [], identifier: "com.example.Hello", version: "1.0.0") }

    assert_equal [[], []], [recorded.runs, recorded.reads]
  end

  # The framework fledge.NAME, whose binary for each slice is a file of
  # its text, with the privacy manifest at +manifest+ for the device's.
  private def xcframework(name, manifest = nil)
    slices = %w[ios-arm64 ios-arm64-simulator].to_h do |slice|
      path = File.join(@dir, "#{name}-#{slice}.dylib")
      File.write(path, "#{name} #{slice}")
      [slice, path]
    end
    Fledge::MobileProject::IOSFrameworks::Framework.new("fledge.#{name}", slices, manifest ? { "ios-arm64" => manifest } : {}, nil)
  end
end
