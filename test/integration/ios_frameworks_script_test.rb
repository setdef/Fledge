# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/ios"
require "json"
require "open3"

# The build phase's script of an iOS project,
# lib/fledge/templates/ios/fledge-frameworks.sh, run with /bin/sh as Xcode
# runs it, over a project and a built app written here, whose libraries are
# the Mac's own dynamic libraries. It runs where Apple's tools do, on a Mac.
class IOSFrameworksScriptTest < Minitest::Test
  include IOSRequired

  SCRIPT = File.expand_path("../../lib/fledge/templates/ios/fledge-frameworks.sh", __dir__)
  SLICE = "ios-arm64-simulator"
  EXTENSION = "lib/ruby/4.1.0/arm64-darwin/etc.bundle"
  GEM_PATHS = ["app/gems/adder/lib/adder/adder.bundle", "lib/ruby/gems/4.1.0/extensions/adder.bundle"].freeze

  def setup
    ios_missing("Apple's tools run on a Mac only") unless Fledge::Platform.local.name == "arm64-darwin"
    @dir = Dir.mktmpdir("fledge frameworks ")
    @project = File.join(@dir, "My App-ios")
    @app = File.join(@dir, "Build Products", "My App.app")
    write_ruby
    write_gem("fledgeext.adder.adder.bundle", GEM_PATHS)
    write_gem("fledgelib.SDL3", [""])
    File.write(File.join(@project, "fledge", "main.rb"), "puts 1\n")
    File.write(File.join(@project, "fledge.symlinks"), "app/current\t../main.rb\nlib/away\t/nowhere\n")
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
  end

  def test_each_library_is_a_signed_framework_with_its_install_name_and_a_link_at_each_path
    out, status = run_script

    assert_predicate status, :success?, out
    assert_equal %w[OutfittedRubyGMP fledgeext.adder.adder.bundle fledgelib.SDL3 outfittedrubyext.etc.bundle], frameworks
    frameworks.each do |name|
      folder = File.join(@app, "Frameworks", "#{name}.framework")
      assert_equal "@rpath/#{name}.framework/#{name}", install_name(File.join(folder, name))
      assert_signed folder
      info = JSON.parse(capture("plutil", "-convert", "json", "-o", "-", File.join(folder, "Info.plist")))
      assert_equal [name, "com.example.App.#{name}", "1.2.3", ["iPhoneSimulator"]],
        info.values_at("CFBundleExecutable", "CFBundleIdentifier", "CFBundleVersion", "CFBundleSupportedPlatforms")
    end
    assert_path_exists File.join(@app, "Frameworks", "outfittedrubyext.etc.bundle.framework", "PrivacyInfo.xcprivacy")
    assert_links_to "outfittedrubyext.etc.bundle", EXTENSION
    assert_links_to "OutfittedRuby", "lib/libruby.dylib"
    GEM_PATHS.each { |path| assert_links_to "fledgeext.adder.adder.bundle", path }
    assert_equal "puts 1\n", File.read(File.join(@app, "fledge", "main.rb"))
    assert_equal "a certificate\n", File.read(File.join(@app, "fledge", "libexec", "cert.pem"))
    assert_equal %w[../main.rb /nowhere], %w[app/current lib/away].map { |path| File.readlink(File.join(@app, "fledge", path)) }
  end

  def test_the_apps_links_change_with_their_list
    out, status = run_script
    assert_predicate status, :success?, out

    File.write(File.join(@project, "fledge.symlinks"), "app/other\tmain.rb\n")
    out, status = run_script

    assert_predicate status, :success?, out
    assert_equal "main.rb", File.readlink(File.join(@app, "fledge", "app", "other"))
    refute File.symlink?(File.join(@app, "fledge", "app", "current"))
  end

  def test_a_missing_list_of_the_apps_links_fails_the_build
    File.delete(File.join(@project, "fledge.symlinks"))

    out, status = run_script

    refute_predicate status, :success?
    assert_includes out, "fledge.symlinks"
  end

  # A framework is made again when anything it is made of changed, and
  # only then, so that an unchanged build takes no longer than it must.
  def test_an_unchanged_build_makes_no_framework_again
    assert_empty remade { nil }
  end

  # An unchanged build's time is mostly the processes the phase starts, so
  # it starts none for each framework or link: none that makes, signs, or
  # links anything, and md5 a fixed number of times.
  def test_an_unchanged_build_starts_no_process_for_each_framework_or_link
    out, status = run_script
    assert_predicate status, :success?, out

    started = started_by { run_script }

    assert_equal %w[md5], started.uniq - %w[awk cat cut ditto mkdir rm tr mv xargs]
    assert_operator started.count("md5"), :<=, 6
  end

  def test_a_library_whose_bytes_changed_has_its_framework_alone_made_again
    changed = remade { dylib(File.join(@project, "Libraries", SLICE, "fledgelib.SDL3"), "int changed(void) { return 2; }") }

    assert_equal ["fledgelib.SDL3"], changed
  end

  def test_one_of_rubys_libraries_whose_bytes_changed_has_its_framework_alone_made_again
    changed = remade { dylib(File.join(@project, "OutfittedRuby.xcframework", SLICE, EXTENSION), "int changed(void) { return 2; }") }

    assert_equal ["outfittedrubyext.etc.bundle"], changed
  end

  def test_a_privacy_manifest_that_changed_has_its_framework_alone_made_again
    manifest = File.join(@project, "OutfittedRuby.xcframework", SLICE, "privacy", "outfittedrubyext.etc.bundle.xcprivacy")

    changed = remade { File.write(manifest, "<plist><dict/></plist>\n") }

    assert_equal ["outfittedrubyext.etc.bundle"], changed
    assert_equal "<plist><dict/></plist>\n", File.read(File.join(framework("outfittedrubyext.etc.bundle"), "PrivacyInfo.xcprivacy"))
    assert_equal ["outfittedrubyext.etc.bundle"], remade(&-> { File.delete(manifest) })
    refute_path_exists File.join(framework("outfittedrubyext.etc.bundle"), "PrivacyInfo.xcprivacy")
  end

  def test_another_slice_has_every_framework_made_again
    device = File.join(@project, "OutfittedRuby.xcframework", "ios-arm64")
    FileUtils.cp_r(File.join(@project, "OutfittedRuby.xcframework", SLICE), device)
    FileUtils.cp_r(File.join(@project, "Libraries", SLICE), File.join(@project, "Libraries", "ios-arm64"))

    changed = remade({ "FLEDGE_SLICE" => "ios-arm64", "PLATFORM_NAME" => "iphoneos" }) { nil }

    assert_equal all_frameworks, changed
  end

  # What else a framework is made of, each changed by the build phase's
  # environment alone.
  SETTINGS = {
    "identifier" => { "PRODUCT_BUNDLE_IDENTIFIER" => "com.example.Other" },
    "version" => { "MARKETING_VERSION" => "2.0.0" },
    "build of Xcode" => { "XCODE_PRODUCT_BUILD_VERSION" => "27C48" },
    "identity" => { "EXPANDED_CODE_SIGN_IDENTITY" => "-" },
    "signing flags" => { "OTHER_CODE_SIGN_FLAGS" => "--generate-entitlement-der" },
    "signing" => { "CODE_SIGNING_ALLOWED" => "NO" },
  }.freeze

  SETTINGS.each do |input, env|
    define_method("test_another_#{input.tr(' ', '_')}_has_every_framework_made_again") do
      changed = remade(env) { nil }

      assert_equal all_frameworks, changed
    end
  end

  def test_a_script_that_changed_has_every_framework_made_again
    script = File.join(@dir, "fledge-frameworks.sh")
    FileUtils.cp(SCRIPT, script)

    changed = remade({}, script) { File.write(script, "# changed\n", mode: "a") }

    assert_equal all_frameworks, changed
  end

  def test_a_framework_something_else_changed_is_made_again
    changed = remade { File.write(File.join(framework("fledgelib.SDL3"), "fledgelib.SDL3"), "not what the phase made\n") }

    assert_equal ["fledgelib.SDL3"], changed
    assert_equal "@rpath/fledgelib.SDL3.framework/fledgelib.SDL3", install_name(File.join(framework("fledgelib.SDL3"), "fledgelib.SDL3"))
  end

  # A library the project no longer has leaves no framework behind, and
  # one that Xcode embeds, as it embeds FledgeRuby's, stays.
  def test_the_next_build_removes_the_frameworks_the_last_one_made_and_no_other
    assert_predicate run_script.last, :success?
    FileUtils.mkdir_p(File.join(@app, "Frameworks", "FledgeRuby.framework"))
    File.write(File.join(@project, "Libraries", SLICE, "fledge.links"), "fledgelib.SDL3\t\n")

    out, status = run_script

    assert_predicate status, :success?, out
    assert_equal %w[FledgeRuby OutfittedRubyGMP fledgelib.SDL3 outfittedrubyext.etc.bundle], frameworks
  end

  def test_the_script_signs_nothing_where_xcode_signs_nothing
    out, status = run_script("CODE_SIGNING_ALLOWED" => "NO")

    assert_predicate status, :success?, out
    refute_path_exists File.join(@app, "Frameworks", "fledgelib.SDL3.framework", "_CodeSignature")
  end

  def test_a_library_that_is_not_one_fails_the_build
    File.write(File.join(@project, "Libraries", SLICE, "fledgelib.SDL3"), "not a library\n")

    out, status = run_script

    refute_predicate status, :success?
    assert_includes out, "fledgelib.SDL3"
  end

  # fledge ios project writes a list for each slice, empty for an app
  # whose gems built no library.
  def test_an_empty_list_of_the_gems_libraries_makes_rubys_frameworks_alone
    File.write(File.join(@project, "Libraries", SLICE, "fledge.links"), "")

    out, status = run_script

    assert_predicate status, :success?, out
    assert_equal %w[OutfittedRubyGMP outfittedrubyext.etc.bundle], frameworks
  end

  def test_a_missing_list_of_the_gems_libraries_fails_the_build
    File.delete(File.join(@project, "Libraries", SLICE, "fledge.links"))

    out, status = run_script

    refute_predicate status, :success?, out
    assert_includes out, "fledge.links"
  end

  def test_a_library_the_list_names_that_is_missing_fails_the_build_with_its_name
    File.delete(File.join(@project, "Libraries", SLICE, "fledgelib.SDL3"))

    out, status = run_script

    refute_predicate status, :success?, out
    assert_includes out, "fledgelib.SDL3"
  end

  def test_a_library_that_cannot_be_signed_fails_the_build
    out, status = run_script("EXPANDED_CODE_SIGN_IDENTITY" => "no such identity")

    refute_predicate status, :success?, out
  end

  # Xcode signs the app again when its signature is gone, and knows of
  # nothing this phase writes, so the phase removes the signature whenever
  # what it put in the app differs from the last time.
  def test_the_first_build_removes_the_apps_signature
    assert removes_signature?({ "TARGET_TEMP_DIR" => File.join(@dir, "another") }) { nil }
  end

  def test_an_unchanged_build_keeps_the_apps_signature
    refute removes_signature? { nil }
  end

  CHANGES = {
    "a file's bytes changed" => -> (test) { test.write_app("main.rb", "puts 2\n") },
    "a file was added" => -> (test) { test.write_app("added.rb", "") },
    "a file was deleted" => -> (test) { test.delete_app("main.rb") },
    "a file's mode changed" => -> (test) { test.chmod_app("main.rb", 0o755) },
    "a link changed" => -> (test) { test.write_links("app/current\t../other.rb\n") },
    "a library's bytes changed" => -> (test) { test.change_library("fledgelib.SDL3") },
    "a gem's library left" => -> (test) { test.list_gem_libraries("fledgelib.SDL3\t\n") },
  }.freeze

  CHANGES.each do |name, change|
    define_method("test_a_build_after_#{name.tr(' ', '_').delete("'")}_removes_the_apps_signature") do
      assert removes_signature? { change.call(self) }
    end
  end

  # A build that stops between the removal and the note of what the app
  # holds removes the signature again, and so does one whose note is gone.
  def test_a_build_with_no_note_of_the_last_one_removes_the_apps_signature
    assert removes_signature? { File.delete(File.join(@dir, "temp", "fledge-app.md5")) }
  end

  def write_app(path, content) = File.write(File.join(@project, "fledge", path), content)

  def delete_app(path) = File.delete(File.join(@project, "fledge", path))

  def chmod_app(path, mode) = File.chmod(mode, File.join(@project, "fledge", path))

  def write_links(lines) = File.write(File.join(@project, "fledge.symlinks"), lines)

  def change_library(name) = dylib(File.join(@project, "Libraries", SLICE, name), "int changed(void) { return 2; }")

  def list_gem_libraries(lines) = File.write(File.join(@project, "Libraries", SLICE, "fledge.links"), lines)

  # Whether a build after another, the block run between the two and +env+
  # beside the second's environment, removes the signature Xcode left on
  # the app.
  private def removes_signature?(env = {})
    out, status = run_script
    assert_predicate status, :success?, out
    signature = File.join(@app, "_CodeSignature")
    FileUtils.mkdir_p(signature)
    File.write(File.join(signature, "CodeResources"), "a seal\n")
    yield
    out, status = run_script(env)
    assert_predicate status, :success?, out
    !File.exist?(signature)
  end

  # The names of the programs the block's build started by name, of those
  # that make, sign, link, or digest a file, noted by stand-ins first on
  # its PATH.
  private def started_by
    stand_ins = File.join(@dir, "stand-ins")
    log = File.join(@dir, "started")
    FileUtils.mkdir_p(stand_ins)
    %w[awk basename cat chmod codesign cp cut dirname ditto ln md5 mkdir mv rm sed tr xargs xcrun].each do |name|
      real = ["/bin", "/usr/bin", "/sbin"].map { |folder| File.join(folder, name) }.find { |path| File.executable?(path) }
      File.write(File.join(stand_ins, name), "#!/bin/sh\necho #{name} >> '#{log}'\nexec #{real} \"$@\"\n", perm: 0o755)
    end
    @path = "#{stand_ins}:#{ENV.fetch('PATH')}"
    out, status = yield
    @path = nil
    assert_predicate status, :success?, out
    File.readlines(log, chomp: true)
  end

  private def framework(name)
    File.join(@app, "Frameworks", "#{name}.framework")
  end

  private def all_frameworks
    %w[OutfittedRubyGMP fledgeext.adder.adder.bundle fledgelib.SDL3 outfittedrubyext.etc.bundle]
  end

  # The frameworks a build after another made again, the block run between
  # the two, the second with +env+ beside the first's environment and
  # +script+ for the phase.
  private def remade(env = {}, script = SCRIPT)
    out, status = run_script({}, script)
    assert_predicate status, :success?, out
    before = written
    yield
    out, status = run_script(env, script)
    assert_predicate status, :success?, out
    written.reject { |name, at| before[name] == at }.keys.sort
  end

  # When each framework's Info.plist, which the phase writes anew with each
  # framework it makes, was written.
  private def written
    frameworks.to_h do |name|
      stat = File.stat(File.join(framework(name), "Info.plist"))
      [name, [stat.ino, stat.mtime]]
    end
  end

  private def run_script(env = {}, script = SCRIPT)
    environment = {
      "PROJECT_DIR" => @project,
      "FLEDGE_SLICE" => SLICE,
      "PLATFORM_NAME" => "iphonesimulator",
      "TARGET_BUILD_DIR" => File.dirname(@app),
      "UNLOCALIZED_RESOURCES_FOLDER_PATH" => File.basename(@app),
      "WRAPPER_NAME" => File.basename(@app),
      "FRAMEWORKS_FOLDER_PATH" => "#{File.basename(@app)}/Frameworks",
      "TARGET_TEMP_DIR" => File.join(@dir, "temp"),
      "PRODUCT_BUNDLE_IDENTIFIER" => "com.example.App",
      "MARKETING_VERSION" => "1.2.3",
      "CODE_SIGNING_ALLOWED" => "YES",
    }.merge(env)
    environment["PATH"] = @path if @path
    Open3.capture2e(environment, "/bin/sh", script)
  end

  # The slice's Ruby: its library, one of its extensions with a privacy
  # manifest, GMP, and the list that names their frameworks.
  private def write_ruby
    slice = File.join(@project, "OutfittedRuby.xcframework", SLICE)
    ["lib/libruby.dylib", "lib/libgmp.dylib", EXTENSION].each { |path| dylib(File.join(slice, path)) }
    FileUtils.mkdir_p([File.join(slice, "libexec"), File.join(slice, "include"), File.join(slice, "privacy"), File.join(@project, "fledge")])
    File.write(File.join(slice, "libexec", "cert.pem"), "a certificate\n")
    File.write(File.join(slice, "privacy", "outfittedrubyext.etc.bundle.xcprivacy"), "<plist/>\n")
    File.write(File.join(slice, "outfit.links"),
      "OutfittedRuby\tlib/libruby.dylib\noutfittedrubyext.etc.bundle\t#{EXTENSION}\nOutfittedRubyGMP\tlib/libgmp.dylib\n")
  end

  private def write_gem(name, paths)
    folder = File.join(@project, "Libraries", SLICE)
    dylib(File.join(folder, name))
    File.write(File.join(folder, "fledge.links"), paths.map { |path| "#{name}\t#{path}\n" }.join, mode: "a")
  end

  private def dylib(path, code = "int fledge_library(void) { return 1; }")
    FileUtils.mkdir_p(File.dirname(path))
    source = File.join(@dir, "library.c")
    File.write(source, "#{code}\n")
    capture("xcrun", "clang", "-dynamiclib", "-Wl,-headerpad_max_install_names", source, "-o", path)
  end

  private def frameworks
    Dir.children(File.join(@app, "Frameworks")).map { |name| name.delete_suffix(".framework") }.sort
  end

  # The link at +path+ in the app's fledge/ folder leads, relatively, to the
  # binary of the framework +name+, whether or not it is there.
  private def assert_links_to(name, path)
    link = File.join(@app, "fledge", path)
    assert_equal File.join(@app, "Frameworks", "#{name}.framework", name), File.expand_path(File.readlink(link), File.dirname(link)), path
  end

  private def install_name(binary)
    capture("xcrun", "otool", "-D", binary).lines.last.strip
  end

  private def assert_signed(folder)
    out, status = Open3.capture2e("codesign", "--verify", "--strict", folder)
    assert_predicate status, :success?, out
  end

  private def capture(*command)
    out, status = Open3.capture2(*command)
    assert_predicate status, :success?, command.join(" ")
    out
  end
end
