# frozen_string_literal: true

require_relative "test_helper"

# Fledge::MobileProject::IOSLibraries: what an iOS app's frameworks of
# gems' extensions and of libraries for Ruby's ffi are named, and the
# list of them and the paths where the gems look for them, from libraries
# described in memory. The frameworks themselves, made by the build
# phase, are test/integration/ios_frameworks_script_test.rb's.
class IOSLibrariesTest < Minitest::Test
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

  # The dynamic library made of a static one from outside the gems has
  # its framework's install name from the link that makes it, which the
  # app and the extensions record, so ForeignLibrary's name is one a
  # framework may have.
  def test_a_static_librarys_framework_is_named_in_the_characters_its_install_name_keeps
    name = Fledge::MobileExtensions::ForeignLibrary.name_for("/sdl/lib/libmy_lib++.a")

    assert_equal "fledgelib.my-lib--", name
  end

  # A gem's extension built as a file is a framework like a library for
  # ffi, with a line in each slice's list for each path where a desktop
  # has its file.
  def test_an_extension_built_as_a_file_is_listed_for_each_of_its_paths
    File.write(File.join(@dir, "adder.bundle"), "Mach-O adder")
    adder = extension("adder", "adder/adder", links: ["app/gems/adder/lib/adder/adder.bundle", "lib/ruby/gems/adder.bundle"])
    libraries = libraries({ "ios-arm64" => [], "ios-arm64-simulator" => [] }, [adder])

    libraries.place(@dir)

    name = "fledgeext.adder.adder.bundle"
    assert_equal ["app/gems/adder/lib/adder/adder.bundle", "lib/ruby/gems/adder.bundle"], libraries.links
    assert_equal "#{name}\tapp/gems/adder/lib/adder/adder.bundle\n#{name}\tlib/ruby/gems/adder.bundle\n",
      File.read(File.join(@dir, "Libraries", "ios-arm64", "fledge.links"))
    assert_equal "Mach-O adder", File.read(File.join(@dir, "Libraries", "ios-arm64-simulator", name))
  end

  # A static library from outside the gems, made dynamic, is a framework
  # named for the library, which the app links, and which no gem looks
  # for by a path.
  def test_a_static_library_from_outside_the_gems_is_linked_and_listed_with_no_path
    sdl = Fledge::MobileExtensions::ForeignLibrary.new(gem: "sdl_demo", file: "libSDL3.a", path: File.join(@dir, "fledgelib.SDL3.dylib"), links: [])
    File.write(sdl.path, "Mach-O SDL")
    libraries = libraries({ "ios-arm64" => [], "ios-arm64-simulator" => [] }, [], [sdl])

    libraries.place(@dir)

    assert_empty libraries.links
    assert_equal ["\"$(PROJECT_DIR)/Libraries/$(FLEDGE_SLICE)/fledgelib.SDL3\""], libraries.link_flags
    assert_equal "fledgelib.SDL3\t\n", File.read(File.join(@dir, "Libraries", "ios-arm64", "fledge.links"))
  end

  # A gem names its libraries' paths: one that would end its line early, or
  # lead out of the app's Ruby root, is refused.
  def test_a_path_the_list_cannot_hold_is_refused
    ["app/gems/a\tb/x.bundle", "app/gems/a\nb/x.bundle", "../outside/x.bundle"].each do |path|
      File.write(File.join(@dir, "adder.bundle"), "Mach-O adder")
      libraries = libraries({ "ios-arm64" => [], "ios-arm64-simulator" => [] }, [extension("adder", "adder/adder", links: [path])])

      error = assert_raises(Fledge::Error) { libraries.place(@dir) }

      assert_includes error.message, path.inspect
    end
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

  private def library(gem, file)
    Fledge::MobileExtensions::FfiLibrary.new(gem:, file:, path: File.join(@dir, File.basename(file)), links: ["app/gems/#{gem}/#{file}"])
  end

  private def extension(gem, feature, links: ["app/gems/#{gem}/lib/#{feature}.bundle"])
    Fledge::MobileExtensions::Library.new(gem:, feature:, path: File.join(@dir, "#{File.basename(feature)}.bundle"), flags: [], links:)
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
    Fledge::MobileProject::IOSLibraries.new(built)
  end
end
