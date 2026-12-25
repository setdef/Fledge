# frozen_string_literal: true

require "find"
require_relative "test_helper"
require_relative "support/fake_extensions"
require_relative "../lib/fledge/mobile_project"

# A host copies a template's file to replace it at its path, with Fledge's
# marks in it, so those paths, and the marks Fledge fills in a host's
# copy of each, are frozen for 1.x. A new file or mark is compatible; a
# path or a mark that goes away breaks every host that copied it.
class MobileTemplateContractTest < Minitest::Test
  PATHS = {
    "ios" => %w[
      Host/Assets.xcassets/AppIcon.appiconset/Contents.json
      Host/Assets.xcassets/Contents.json
      Host/Info.plist
      Host/PrivacyInfo.xcprivacy
      Host/main.m
      project.yml
    ],
    "android" => %w[
      .gitignore
      build.gradle
      gradle.properties
      gradle/wrapper/gradle-wrapper.jar
      gradle/wrapper/gradle-wrapper.properties
      gradlew
      gradlew.bat
      settings.gradle
      src/main/AndroidManifest.xml
      src/main/java/org/setdef/fledge/host/MainActivity.java
      src/main/res/values/strings.xml
    ],
  }.freeze

  # The marks in each template file.
  MARKS = {
    "ios" => { "fledge-spec.yml" => %w[APP_ICON BUILD IDENTIFIER LDFLAGS NAME VERSION] },
    "android" => {
      "fledge.gradle" => %w[APPLICATION_ID VERSION_CODE VERSION_NAME],
      "settings.gradle" => %w[AGP PROJECT_NAME],
      "src/main/AndroidManifest.xml" => %w[ICON],
      "src/main/java/org/setdef/fledge/host/MainActivity.java" => %w[LOAD_EXTENSIONS],
      "src/main/res/values/strings.xml" => %w[NAME],
    },
  }.freeze

  # The marks Fledge fills in a host's copy of each path, which a host
  # copied from a template that held them there, wherever the template
  # holds them now.
  HOST_MARKS = {
    "ios" => { "project.yml" => %w[APP_ICON EXTENSIONS IDENTIFIER LDFLAGS NAME RUBY_EMBED VERSION] },
    "android" => {
      "build.gradle" => %w[APPLICATION_ID VERSION_CODE VERSION_NAME],
      "settings.gradle" => %w[AGP PROJECT_NAME],
      "src/main/AndroidManifest.xml" => %w[ICON],
      "src/main/java/org/setdef/fledge/host/MainActivity.java" => %w[LOAD_EXTENSIONS],
      "src/main/res/values/strings.xml" => %w[NAME],
    },
  }.freeze

  # The native libraries an Android host may load by name, frozen with
  # the paths: a host that owns
  # startup names its libraries in a fixed list, as SDL's SDLActivity
  # does in getLibraries(), and fails to start when one is missing, so a
  # name that is not in every app it is promised for breaks every such
  # host, whether or not Fledge's own MainActivity still loads it.
  # libfledgeruby.so is the runtime's AAR's, in every app.
  ANDROID_LIBRARIES = %w[fledgeruby].freeze

  def template(system)
    File.join(Fledge::MobileProject::TEMPLATES, system)
  end

  def files(system)
    Find.find(template(system)).select { |path| File.file?(path) }.map { |path| path.delete_prefix("#{template(system)}/") }
  end

  def marks(system, path)
    File.binread(File.join(template(system), path)).scrub.scan(Fledge::MobileProject::TOKEN).flatten.uniq.sort
  end

  %w[ios android].each do |system|
    define_method(:"test_every_path_#{system}_hosts_may_replace_is_still_there") do
      assert_empty PATHS.fetch(system) - files(system), "These paths are frozen for 1.x: a host replaces them by name"
    end

    define_method(:"test_every_mark_#{system}_hosts_may_copy_is_still_filled") do
      project = project_with_host(system, HOST_MARKS.fetch(system).transform_values { |names| names.map { |name| "#{name}: @@#{name}@@\n" }.join })

      HOST_MARKS.fetch(system).each_key do |path|
        assert_empty File.read(File.join(project, path)).scan(Fledge::MobileProject::TOKEN),
          "The marks of #{path} are frozen for 1.x: a host copies them, and Fledge fills them"
      end
    end

    # A new mark is compatible, and once a host can copy it, frozen too
    # (HOST_MARKS).
    define_method(:"test_the_snapshot_of_#{system}_marks_is_complete") do
      found = files(system).filter_map { |path| [path, marks(system, path)] unless marks(system, path).empty? }.to_h

      assert_equal MARKS.fetch(system), found,
        "A mark was added or moved: add it to MARKS, and to HOST_MARKS for each path a host may copy it in, where it is frozen"
    end
  end

  # libfledgeruby.so comes in Fledge's AAR, and the libruby.so it links in
  # Outfit's, which the project's fledge.gradle names; the runtime's build
  # checks the first AAR holds it.
  def test_an_android_project_carries_libfledgeruby_and_outfits_libruby_from_the_runtimes_aars
    project = android_project(nil)

    assert_includes ANDROID_LIBRARIES, "fledgeruby"
    assert_path_exists File.join(project, "libs", "FledgeRuby.aar")
    assert_path_exists File.join(project, "libs", "OutfittedRuby.aar")
    assert_includes File.read(File.join(project, "fledge.gradle")), "implementation files('libs/FledgeRuby.aar', 'libs/OutfittedRuby.aar')"
    assert_equal FakeRuntime::ANDROID_LINKS, File.read(File.join(project, "fledge", "fledge.links")).lines.first(2).join,
      "the project's fledge.links begins with the runtime's outfit.links"
  end

  # No library named libfledgeext.so is in an app, whatever its extensions
  # came to: a host that loads it by name no longer starts.
  {
    "an extension built as a file" => { libraries: ["adder/adder"] },
    "a build that gave no extension" => { libraries: [] },
  }.each do |case_name, extensions|
    define_method(:"test_an_android_app_with_#{case_name.tr(' ', '_')}_carries_no_libfledgeext") do
      project = android_project(extensions)

      %w[arm64-v8a x86_64].each do |abi|
        refute_path_exists File.join(project, "src", "main", "jniLibs", abi, "libfledgeext.so"), "#{case_name}: #{abi}"
      end
    end
  end

  def test_an_android_app_with_no_extension_carries_no_libfledgeext
    refute_path_exists File.join(android_project(nil), "src", "main", "jniLibs")
  end

  # Writes the Android project of a script app whose gems' extensions
  # came to +extensions+ (the features built as files) for both ABIs, or that has none, and returns its folder.
  private def android_project(extensions)
    dir = Dir.mktmpdir
    @dirs = [*@dirs, dir]
    app = Fledge::App.at(FakeApp.write(dir).tap { |root| File.write(File.join(root, "fledge.kdl"), "identifier \"com.example.Hello\"\n") })
    runtime = FakeRuntime.write_mobile(dir, Fledge::MobilePlatform.find("android"))
    compiler = extensions && FakeExtensions.new(built(dir, **extensions))
    Fledge::MobileProject::Android.new(app:, runtime:, out: File.join(dir, "dist"), extensions: compiler).call
  end

  # Writes +system+'s project of a script app whose host holds +files+,
  # by path, with the packaging setting every Android app needs, and
  # returns its folder. XcodeGen is not run.
  private def project_with_host(system, files)
    dir = Dir.mktmpdir
    @dirs = [*@dirs, dir]
    root = FakeApp.write(dir)
    File.write(File.join(root, "fledge.kdl"), "identifier \"com.example.Hello\"\n#{system} {\n    host \"host\"\n}\n")
    files.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(root, "host", path)))
      File.write(File.join(root, "host", path), (path == "build.gradle") ? "#{text}useLegacyPackaging = true\n" : text)
    end
    phone = Fledge::MobilePlatform.find(system)
    runtime = FakeRuntime.write_mobile(dir, phone)
    app = Fledge::App.at(root)
    writer = Fledge::MobileProject.for(phone).new(app:, runtime:, out: File.join(dir, "dist"), host: Fledge::MobileProject::Host.for(app, phone))
    run = Fledge::Command.method(:run)
    Fledge::Command.define_singleton_method(:run) { |*command, **options| (command.first == "xcodegen") ? "" : run.call(*command, **options) }
    begin
      writer.call
    ensure
      Fledge::Command.define_singleton_method(:run, run)
    end
  end

  private def built(dir, libraries:)
    targets = { "aarch64-linux-android" => "arm64-v8a", "x86_64-linux-android" => "x86_64" }.to_h do |name, abi|
      target = Fledge::MobileExtensions::Target.new(name:, root: dir, arch_dir: dir, libdir: dir, environment: {}, abi:)
      files = libraries.map do |feature|
        path = File.join(dir, abi, "#{feature}.so")
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, "ELF #{feature}")
        Fledge::MobileExtensions::Library.new(gem: "adder", feature:, path:, flags: [], links: ["app/gems/#{feature}.so"])
      end
      [name, Fledge::MobileExtensions::TargetBuild.new(target:, libraries: files, ffi_libraries: [])]
    end
    Fledge::MobileExtensions::Built.new(targets:, ndk: nil, left: [], apart: {})
  end

  def teardown
    (@dirs || []).each { |dir| FileUtils.rm_rf(dir) }
  end
end
