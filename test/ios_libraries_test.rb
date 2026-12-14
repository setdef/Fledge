# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/recorded_commands"

# Fledge::MobileProject::IOSLibraries: what an iOS app's frameworks of
# gems' extensions and of libraries for Ruby's ffi are named, what each one's Info.plist says,
# and the links at the paths where the gems look for them, from
# libraries described in memory. The frameworks themselves, made with
# Xcode's tools, are test/integration/mobile_extensions_build_test.rb's.
class IOSLibrariesTest < Minitest::Test
  include RecordedCommands

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # A framework is named for the gem and the library's path in it, as
  # Android's libfledgeffi.GEM.PATH.so is, with the characters a bundle
  # identifier cannot hold as hyphens, since the name ends one.
  def test_a_framework_is_named_for_its_gem_and_path_in_characters_a_bundle_identifier_takes
    names = [library("llhttp-ffi", "ext/aarch64-darwin/libllhttp-ext.bundle"), library("scrypt", "ext/scrypt/aarch64-darwin/libscrypt_ext.bundle")]
      .map { |each| Fledge::MobileProject::IOSLibraries.framework_name(each) }

    assert_equal %w[fledgeffi.llhttp-ffi.ext.aarch64-darwin.libllhttp-ext.bundle fledgeffi.scrypt.ext.scrypt.aarch64-darwin.libscrypt-ext.bundle],
      names
  end

  # A gem's extension's framework is named for its feature and its
  # file's extension, as the runtime's outfittedrubyext.cgi.escape.bundle
  # is, with the same hyphens.
  def test_an_extensions_framework_is_named_for_its_feature
    names = [extension("adder", "adder/adder"), extension("snake", "snake_case/snake_case")]
      .map { |each| Fledge::MobileProject::IOSLibraries.framework_name(each) }

    assert_equal %w[fledgeext.adder.adder.bundle fledgeext.snake-case.snake-case.bundle], names
  end

  # A gem's extension built as a file is a framework like a library for
  # ffi, with a link at each path where a desktop has its file.
  def test_an_extension_built_as_a_file_is_a_framework_linked_from_each_of_its_paths
    root = File.join(@dir, "fledge")
    adder = extension("adder", "adder/adder")
    libraries = libraries({ "ios-arm64" => [], "ios-arm64-simulator" => [] }, [adder])

    frameworks = libraries.frameworks
    libraries.link(root)

    assert_equal({ "fledgeext.adder.adder.bundle" => { "ios-arm64" => adder, "ios-arm64-simulator" => adder } }, frameworks)
    assert_equal "../../../../../../Frameworks/fledgeext.adder.adder.bundle.framework/fledgeext.adder.adder.bundle",
      File.readlink(File.join(root, "app/gems/adder/lib/adder/adder.bundle"))
  end

  # A static library from outside the gems, made dynamic, is a framework
  # named for the library, which the app links as well as embeds, and to
  # which no link leads, since no gem looks for it by a path.
  def test_a_static_library_from_outside_the_gems_is_a_framework_the_app_links
    root = File.join(@dir, "fledge")
    sdl = Fledge::MobileExtensions::ForeignLibrary.new(gem: "sdl_demo", file: "libSDL3.a", path: File.join(@dir, "fledgelib.SDL3"), links: [])
    libraries = libraries({ "ios-arm64" => [], "ios-arm64-simulator" => [] }, [], [sdl])

    frameworks = libraries.frameworks
    libraries.link(root)

    assert_equal({ "fledgelib.SDL3" => { "ios-arm64" => sdl, "ios-arm64-simulator" => sdl } }, frameworks)
    assert_equal ["fledgelib.SDL3"], libraries.linked
    refute_path_exists root
  end

  # The link is relative, so it reaches the framework from wherever the
  # bundle is: up out of fledge/ and each folder of the path, then into
  # Frameworks/. Both paths are expanded, since on Windows an expanded
  # path begins with the drive's letter.
  def test_a_link_leads_from_its_path_in_the_ruby_root_to_the_frameworks_binary
    target = Fledge::MobileProject::IOSLibraries.target("lib/ruby/gems/4.1.0+5/gems/thing-1.0.0/ext/libthing.bundle", "fledgeffi.thing")

    assert_equal "../../../../../../../../Frameworks/fledgeffi.thing.framework/fledgeffi.thing", target
    assert_equal File.expand_path("/App.app/Frameworks/fledgeffi.thing.framework/fledgeffi.thing"),
      File.expand_path(target, "/App.app/fledge/lib/ruby/gems/4.1.0+5/gems/thing-1.0.0/ext")
  end

  # Each slice's framework names its own platform, and the app's
  # identifier, version, and minimum iOS.
  def test_a_frameworks_info_plist_names_its_binary_platform_and_the_apps_identity
    info = Fledge::MobileProject::IOSLibraries.info("fledgeffi.thing", identifier: "com.example.Hello", version: "1.2.3",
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

  # The frameworks are the libraries of both slices, by name.
  def test_the_frameworks_hold_each_slices_library
    device = library("thing", "ext/libthing.bundle")
    simulator = library("thing", "ext/libthing.bundle")

    frameworks = libraries("ios-arm64" => [device], "ios-arm64-simulator" => [simulator]).frameworks

    assert_equal({ "fledgeffi.thing.ext.libthing.bundle" => { "ios-arm64" => device, "ios-arm64-simulator" => simulator } }, frameworks)
  end

  # Two libraries whose frameworks would have one name would overwrite
  # each other: refused, naming both.
  def test_two_libraries_with_one_frameworks_name_are_refused
    error = assert_raises(Fledge::Error) do
      libraries("ios-arm64" => [library("thing", "ext/a_b.so"), library("thing", "ext/a-b.so")]).frameworks
    end

    assert_equal "thing's ext/a_b.so and thing's ext/a-b.so would both be the framework fledgeffi.thing.ext.a-b.so in the iOS app",
      error.message
  end

  # One app holds one set of frameworks for both slices, each an
  # XCFramework of the two.
  def test_slices_that_built_different_libraries_are_refused
    error = assert_raises(Fledge::Error) do
      libraries("ios-arm64" => [library("thing", "ext/a.so")], "ios-arm64-simulator" => [library("thing", "ext/b.so")]).frameworks
    end

    assert_equal "the app's gems built different libraries for each iOS slice: ext/a.so and ext/b.so", error.message
  end

  # A link replaces the file the gem's package held at its path, as
  # llhttp-ffi 0.5.1's holds the library its author built on a Mac.
  def test_a_link_takes_the_place_of_the_packages_file_at_its_path
    root = File.join(@dir, "fledge")
    held = File.join(root, "app/gems/thing/ext/libthing.bundle")
    FileUtils.mkdir_p(File.dirname(held))
    File.write(held, "a Mac's library")
    thing = library("thing", "ext/libthing.bundle")

    libraries("ios-arm64" => [thing], "ios-arm64-simulator" => [thing]).link(root)

    assert_equal "../../../../../Frameworks/fledgeffi.thing.ext.libthing.bundle.framework/fledgeffi.thing.ext.libthing.bundle",
      File.readlink(held)
  end

  # Mach-O files are told by their first bytes; a Java class file, which
  # begins as a universal one does, is not one, and neither is a link.
  def test_mach_o_files_are_told_from_java_class_files_and_links
    files = {
      "thin" => [0xcffaedfe, 0x0c000001].pack("NN"),
      "universal" => [0xcafebabe, 2].pack("NN"),
      "class" => [0xcafebabe, 0x41].pack("NN"),
      "text" => "puts 1\n",
    }
    files.each { |name, bytes| File.binwrite(File.join(@dir, name), bytes) }
    File.symlink("thin", File.join(@dir, "link"))

    found = %w[thin universal class text link].select { |name| Fledge::MobileProject::IOS.mach_o?(File.join(@dir, name)) }

    assert_equal %w[thin universal], found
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
      Fledge::MobileProject::IOSLibraries.xcframeworks(project, [xcframework("a"), xcframework("b", manifest)], identifier: "com.example.Hello",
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

  # A framework the runtime's build indexed is written in its XCFramework
  # in the project, with the index as the XCFramework's Info.plist, and
  # Xcode's tool isn't started to make one.
  def test_a_framework_with_an_index_is_written_in_place_beside_the_index
    project = File.join(@dir, "project")
    index = File.join(@dir, "index.plist")
    File.write(index, "<plist/>")

    recorded = recording_commands(read: "/Xcode/install_name_tool") do
      Fledge::MobileProject::IOSLibraries.xcframeworks(project, [xcframework("a").with(index:)], identifier: "com.example.Hello", version: "1.0.0")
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
        Fledge::MobileProject::IOSLibraries.xcframeworks(File.join(@dir, "project"), [xcframework("a"), xcframework("b")],
          identifier: "com.example.Hello", version: "1.0.0")
      end
    end

    assert_equal "fledge.b: install_name_tool failed (exit 1):\nno room", error.message
  end

  # Nothing is started for an app with no frameworks.
  def test_no_framework_starts_no_tool
    recorded = recording_commands { Fledge::MobileProject::IOSLibraries.xcframeworks(@dir, [], identifier: "com.example.Hello", version: "1.0.0") }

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
    Fledge::MobileProject::IOSLibraries::Framework.new("fledge.#{name}", slices, manifest ? { "ios-arm64" => manifest } : {}, nil)
  end

  private def library(gem, file)
    Fledge::MobileExtensions::FfiLibrary.new(gem:, file:, path: File.join(@dir, File.basename(file)), links: ["app/gems/#{gem}/#{file}"])
  end

  private def extension(gem, feature)
    Fledge::MobileExtensions::Library.new(gem:, feature:, path: File.join(@dir, "#{File.basename(feature)}.bundle"), flags: [],
      links: ["app/gems/#{gem}/lib/#{feature}.bundle"])
  end

  private def libraries(slices, extensions = [], foreign_libraries = [])
    targets = slices.to_h do |slice, ffi_libraries|
      target = Fledge::MobileExtensions::Target.new(name: slice, root: @dir, arch_dir: @dir, libdir: @dir, environment: {}, abi: nil)
      [
        slice,
        Fledge::MobileExtensions::TargetBuild.new(target:, libraries: extensions, ffi_libraries:,
          foreign_libraries:),
]
    end
    built = Fledge::MobileExtensions::Built.new(targets:, ndk: nil, left: [], apart: {})
    Fledge::MobileProject::IOSLibraries.new(built, identifier: "com.example.Hello", version: "1.0.0")
  end
end
