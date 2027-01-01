# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/binaries"
require_relative "../support/gem_app_build"
require "open3"

# The .gem files of an app that makes others (build-tools) and that fledge build
# signs, with the real codesign,
# and with the gem pristine of this Ruby. test/mac_signing_gem_files_test.rb
# covers the rest without a Mac. It signs with the certificate that CI makes, in
# FLEDGE_TEST_SIGN_IDENTITY, whose signatures have their time in them, or else ad
# hoc.
class MacSigningGemFilesIntegrationTest < Minitest::Test
  include GemAppBuild

  CODE = Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib])
  IDENTITY = ENV["FLEDGE_TEST_SIGN_IDENTITY"].to_s.then { |name| name.empty? ? "-" : name }
  SIGN = ["--sign", IDENTITY].freeze
  PLIST = <<~XML
    <?xml version="1.0" encoding="UTF-8"?>
    <plist version="1.0"><dict><key>CFBundleExecutable</key><string>Swift</string><key>CFBundleIdentifier</key><string>com.example.Swift</string></dict></plist>
  XML

  def setup
    skip "codesign is macOS's" unless RUBY_PLATFORM.include?("darwin")
    super
  end

  def teardown
    super if @dir
  end

  # Builds an app that makes others and locks a gem with +files+, and gives the
  # gem and the folder that the app has its gems in.
  def built(files, *options)
    gem = FakeGem.build(@gems, "swift", platform: "arm64-darwin", files:)
    root = project(dependencies: { "swift" => ">= 0" }, locked: [gem])
    File.write(File.join(root, "fledge.kdl"), "build-tools #true\n")
    _, @err, status = build(root, *options, host: "arm64-darwin-25", fledge: Tool.new)
    assert_equal 0, status, @err
    [gem, File.dirname(Dir.glob(File.join(@dir, "dist/**/cache/swift-*.gem")).first, 2)]
  end

  def hardened?(path)
    out, = Open3.capture2e("codesign", "--display", "--verbose=2", path)
    out.match?(/flags=\S+[(,]runtime\)/) && Open3.capture2e("codesign", "--verify", "--strict", path).last.success?
  end

  def code(folder) = Fledge::Signing.code_files(folder, :macho)

  # Apple's notary service looks inside the archives that an app holds, and
  # refuses an app for a compiled file there that its developer didn't sign.
  def test_the_code_in_a_signed_apps_gem_file_is_signed_and_an_unsigned_apps_gem_file_is_the_published_one
    _, gems = built({ "lib/swift.bundle" => CODE }, *SIGN)
    unpacked = Fledge::GemPackage.new(File.join(gems, "cache/swift-1.0.0-arm64-darwin.gem")).on_disk(File.join(@dir, "unpacked"))

    assert hardened?(File.join(unpacked, "lib/swift.bundle"))

    gem, gems = built({ "lib/swift.bundle" => CODE })
    assert_equal File.binread(gem.path), File.binread(File.join(gems, "cache", gem.file_name))
  end

  def test_gem_pristine_leaves_the_code_and_a_bundle_as_the_build_signed_them
    _, gems = built({ "lib/swift.bundle" => CODE, "Swift.app/Contents/MacOS/Swift" => CODE, "Swift.app/Contents/Info.plist" => PLIST }, *SIGN)
    folder = File.join(gems, "gems/swift-1.0.0-arm64-darwin")
    before = files(folder)
    code(folder).each { |path| File.binwrite(path, "changed") }

    pristine(gems)

    assert_equal before, files(folder)
    assert_includes before.keys, "Swift.app/Contents/_CodeSignature/CodeResources"
    assert(code(folder).all? { |path| hardened?(path) })
    out, status = Open3.capture2e("codesign", "--verify", "--strict", "--deep", File.join(folder, "Swift.app"))
    assert_predicate status, :success?, out
  end

  # A bundle's signature seals the code in the bundle, so that code is signed
  # first, whatever its name.
  def test_a_bundle_in_a_gem_is_sealed_with_the_code_in_it_signed
    library = "Swift.app/Contents/Resources/swift.dylib"
    _, gems = built({ "Swift.app/Contents/MacOS/Swift" => CODE, "Swift.app/Contents/Info.plist" => PLIST, library => CODE }, *SIGN)
    unpacked = Fledge::GemPackage.new(File.join(gems, "cache/swift-1.0.0-arm64-darwin.gem")).on_disk(File.join(@dir, "unpacked"))

    [File.join(gems, "gems/swift-1.0.0-arm64-darwin"), unpacked].each do |folder|
      assert hardened?(File.join(folder, library))
      out, status = Open3.capture2e("codesign", "--verify", "--strict", "--deep", File.join(folder, "Swift.app"))
      assert_predicate status, :success?, out
    end
  end

  # An iOS app's layout has the program beside the folders that it seals, and
  # so have some frameworks.
  def test_a_bundle_without_a_contents_folder_is_sealed_with_the_code_in_it_signed
    code = { "Swift.app/Swift" => CODE, "Swift.app/Frameworks/a.dylib" => CODE, "Swift.app/z.dylib" => CODE }
    ["Info.plist", "Resources/Info.plist"].each do |list|
      _, gems = built(code.merge("Swift.app/#{list}" => PLIST), *SIGN)

      out, status = Open3.capture2e("codesign", "--verify", "--strict", File.join(gems, "gems/swift-1.0.0-arm64-darwin/Swift.app/Swift"))
      assert_predicate status, :success?, out
      FileUtils.rm_rf(File.join(@dir, "dist"))
    end
  end

  # fledge can't read a list in binary form, so it can't tell which file to sign
  # last. The app that it builds runs all the same.
  def test_a_bundle_whose_seal_breaks_is_told_and_the_app_is_built
    list = File.join(@dir, "list")
    File.write(list, PLIST)
    Fledge::Command.run("plutil", "-convert", "binary1", list, install: "")
    files = { "Other.app/Swift" => CODE, "Other.app/z.dylib" => CODE, "Other.app/Info.plist" => File.binread(list) }

    _, gems = built(files, *SIGN)

    assert_match(%r{warning: Apple may refuse .* codesign refuses MyApp\S*/Other\.app, which it signed:\n.*: a sealed resource is missing or invalid\n  file modified: .*/z\.dylib\n}, @err)
    %w[Swift z.dylib].each { |name| assert_predicate Open3.capture2e("codesign", "--verify", "--ignore-resources", File.join(gems, "gems/swift-1.0.0-arm64-darwin/Other.app", name)).last, :success? }
  end

  # codesign gives every part of a universal program the signature of one
  # part's Info.plist, as rb-fsevent's program has one of its own in each.
  def test_each_part_of_a_universal_program_verifies_in_the_app_and_in_the_gem_file
    _, gems = built({ "bin/watch" => universal(x86_64: "intel", arm64: "arm"), "bin/once" => universal(x86_64: nil, arm64: "arm") }, *SIGN)
    installed = File.join(gems, "gems/swift-1.0.0-arm64-darwin/bin")
    %w[watch once].each { |name| assert hardened?(File.join(installed, name)), name }
    signed = files(installed)

    pristine(gems)

    assert_equal signed, files(installed)
    File.chmod(0o755, File.join(installed, "watch"))
    assert_equal [0, "arm\n"], Open3.capture2e("arch", "-arm64", File.join(installed, "watch")).then { |out, status| [status.exitstatus, out] }
  end

  # A program with a part for each processor that +parts+ has, which says
  # which it is, and with the Info.plist that is given for the part embedded.
  def universal(**parts)
    thin = parts.map do |processor, name|
      source, list, path = %w[c plist out].map { |type| File.join(@dir, "#{processor}.#{type}") }
      File.write(source, "#include <stdio.h>\nint main(void) { puts(\"#{name}\"); return 0; }\n")
      File.write(list, PLIST.sub("Swift", name.to_s))
      embedded = name ? ["-Wl,-sectcreate,__TEXT,__info_plist,#{list}"] : []
      Fledge::Command.run("clang", "-arch", processor.to_s, "-mmacosx-version-min=14.0", source, *embedded, "-o", path, install: "")
      path
    end
    path = File.join(@dir, "universal")
    Fledge::Command.run("lipo", "-create", *thin, "-output", path, install: "")
    File.binread(path)
  end

  # The installed copy has lost a run path that the author's file has.
  def test_gem_pristine_leaves_signed_code_where_the_build_took_a_run_path_out
    _, gems = built({ "lib/swift.bundle" => Binaries.macho(needed: ["/usr/lib/libSystem.B.dylib"], rpaths: %w[@loader_path/a /opt/b]) }, *SIGN)
    installed = File.join(gems, "gems/swift-1.0.0-arm64-darwin/lib/swift.bundle")
    assert_equal ["@loader_path/a"], run_paths(installed)

    pristine(gems)

    assert_equal ["@loader_path/a", "/opt/b"], run_paths(installed)
    assert hardened?(installed)
  end

  def run_paths(file) = Fledge::Binary.parse({ "x" => File.binread(file) }).fetch("x").rpaths

  def files(folder)
    Dir.glob("**/*", base: folder).select { |path| File.file?(File.join(folder, path)) }.to_h { |path| [path, File.binread(File.join(folder, path))] }
  end

  def pristine(gems)
    out, status = Bundler.with_unbundled_env do
      Open3.capture2e({ "GEM_HOME" => gems, "GEM_PATH" => gems }, RbConfig.ruby, "-S", "gem", "pristine", "swift")
    end
    assert_predicate status, :success?, out
    assert_includes out, "Restored swift-1.0.0"
  end
end
