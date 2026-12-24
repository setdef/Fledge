# frozen_string_literal: true

require_relative "../test_helper"
require "json"
require "open3"
require "stringio"
require_relative "../support/android"
require_relative "../support/ios"
require_relative "../support/phone_builds"
require_relative "../../tasks/mobile_parity"

# Phones' projects written whole, with the real mobile runtimes and tools
# where this computer has them: fledge ios project and fledge android
# project of an app whose gems have extensions, each project's files read
# back. They take longer than the compiles of
# test/integration/mobile_extensions_build_test.rb, which has the rest of
# the extension builds' tests, and are a file of their own so that the two
# run in two processes. The tests skip, and fail where
# FLEDGE_REQUIRE_ANDROID or FLEDGE_REQUIRE_IOS is set, as that file's do
# (AndroidRequired, IOSRequired).
class MobileExtensionsProjectTest < Minitest::Test
  include AndroidRequired
  include IOSRequired
  include PhoneBuilds

  # fledge ios project ships native_phone's C and C++ extension as a
  # framework the app embeds and doesn't link, as each of Ruby's own
  # extensions is: each slice's binary is the dynamic library mkmf
  # links, for that slice's platform, against the runtime's Ruby, with
  # its install name in the framework, and it exports its own Init
  # function, which Ruby's dln looks up. A link at the path where a
  # desktop has the file leads to it, so lib/adder.rb's require_relative
  # finds it there. Nothing is linked into the app or registered, and no
  # Ruby file stands at the extension's path.
  def test_fledge_ios_project_ships_a_c_extension_as_a_framework_linked_from_its_path
    runtimes = real_runtimes("ios")
    project = build_example("ios", "native_phone", runtimes, "NativePhone-ios")

    name = "fledgeext.adder.adder.bundle"
    gem = File.join(project, "fledge", "app", "gems", "adder", "lib", "adder")
    refute_path_exists File.join(gem, "adder.rb")
    assert_equal "../../../../../../Frameworks/#{name}.framework/#{name}", File.readlink(File.join(gem, "adder.bundle"))
    yml = File.read(File.join(project, "fledge-spec.yml"))
    assert_includes yml, "- framework: Frameworks/#{name}.xcframework\n        embed: true\n        link: false"
    refute_includes yml, "FledgeExtensions"
    assert_includes yml, 'OTHER_LDFLAGS: ["$(inherited)","-Wl,-stack_size,0x4000000"]', "the framework links the C++ runtime itself"
    platforms = %w[ios-arm64 ios-arm64-simulator].to_h do |slice|
      binary = File.join(project, "Frameworks", "#{name}.xcframework", slice, "#{name}.framework", name)
      header = Open3.capture2("xcrun", "otool", "-hv", binary).first.lines.last.split
      linked = Open3.capture2("xcrun", "otool", "-L", binary).first
      assert_includes linked, "@rpath/#{name}.framework/#{name}", "#{slice}: its install name"
      assert_includes linked, "@rpath/OutfittedRuby.framework/OutfittedRuby", "#{slice}: Ruby is the runtime's"
      assert_includes Open3.capture2("xcrun", "nm", "-g", "-U", "-j", binary).first.split, "_Init_adder", "#{slice}: dln finds Init_adder"
      [slice, [header[4], Open3.capture2("xcrun", "vtool", "-show-build", binary).first[/platform (\S+)/, 1]]]
    end
    assert_equal({ "ios-arm64" => %w[DYLIB IOS], "ios-arm64-simulator" => %w[DYLIB IOSSIMULATOR] }, platforms)
    marks = Dir.glob(File.join(project, "fledge", "lib", "ruby", "gems", "*", "**", "gem.build_complete"))
    assert_empty marks, "a path gem needs no mark, as on a desktop"
    assert_rubys_extensions_are_what_xcode_makes(project)
  end

  # test/fixtures/rust_phone's gem has a Rust extension, whose extconf.rb
  # calls create_rust_makefile from rb_sys, the fixtures' stand-in for
  # rb-sys's: rb_sys is found among the app's gems, and for iOS the
  # extension is the shared library Cargo makes on a desktop, a framework
  # the app embeds and doesn't link, as an extension mkmf makes is:
  # rustc links each slice's binary with Xcode's clang, for that slice's
  # platform, against the runtime's Ruby, with its install name in the
  # framework, and it exports its own Init function, which Ruby's dln
  # looks up, and looks up no symbol in whatever image defines it. A link
  # at the path where a desktop has the file leads to it. Nothing is
  # linked into the app or registered, and no Ruby file stands at the
  # extension's path.
  def test_fledge_ios_project_ships_a_rust_extension_as_a_framework_linked_from_its_path
    runtimes = real_runtimes("ios")
    rust_targets("ios", %w[aarch64-apple-ios aarch64-apple-ios-sim])
    project = build_example("ios", "rust_phone", runtimes, "RustPhone-ios")

    name = "fledgeext.rusty.rusty.bundle"
    gem = File.join(project, "fledge", "app", "gems", "rusty", "lib", "rusty")
    refute_path_exists File.join(gem, "rusty.rb")
    assert_equal "../../../../../../Frameworks/#{name}.framework/#{name}", File.readlink(File.join(gem, "rusty.bundle"))
    yml = File.read(File.join(project, "fledge-spec.yml"))
    assert_includes yml, "- framework: Frameworks/#{name}.xcframework\n        embed: true\n        link: false"
    platforms = %w[ios-arm64 ios-arm64-simulator].to_h do |slice|
      binary = File.join(project, "Frameworks", "#{name}.xcframework", slice, "#{name}.framework", name)
      header = Open3.capture2("xcrun", "otool", "-hv", binary).first.lines.last.split
      linked = Open3.capture2("xcrun", "otool", "-L", binary).first
      assert_includes linked, "@rpath/#{name}.framework/#{name}", "#{slice}: its install name"
      assert_includes linked, "@rpath/OutfittedRuby.framework/OutfittedRuby", "#{slice}: Ruby is the runtime's"
      assert_includes Open3.capture2("xcrun", "nm", "-g", "-U", "-j", binary).first.split, "_Init_rusty", "#{slice}: dln finds Init_rusty"
      assert_empty Open3.capture2("xcrun", "nm", "-m", "-u", binary).first.lines.grep(/dynamically looked up/),
        "#{slice}: no symbol is looked up in whatever image defines it"
      [slice, [header[4], Open3.capture2("xcrun", "vtool", "-show-build", binary).first[/platform (\S+)/, 1]]]
    end
    assert_equal({ "ios-arm64" => %w[DYLIB IOS], "ios-arm64-simulator" => %w[DYLIB IOSSIMULATOR] }, platforms)
  end

  # For Android, the Rust extension is the shared library Cargo makes on
  # a desktop, a native library of the package, linked from the path in
  # the app's Ruby where a desktop has the file, like an extension mkmf
  # makes: rustc links it with the NDK's compiler, which rb-sys names as
  # the linker, for the ABI's processor, against the runtime's Ruby, and
  # aligned for 16 KB pages; it exports its own Init function, which
  # Ruby's dln looks up. No Ruby file stands at the extension's path.
  def test_fledge_android_project_ships_a_rust_extension_as_a_native_library_linked_from_its_path
    runtimes = real_runtimes("android")
    ndk = android_ndk
    rust_targets("android", %w[aarch64-linux-android x86_64-linux-android])
    project = build_example("android", "rust_phone", runtimes, "RustPhone-android")

    refute_path_exists File.join(project, "fledge", "app", "gems", "rusty", "lib", "rusty", "rusty.rb")
    readelf = File.join(ndk.bin, "llvm-readelf")
    machines = { "arm64-v8a" => "AArch64", "x86_64" => "Advanced Micro Devices X86-64" }.to_h do |abi, machine|
      folder = File.join(project, "src", "main", "jniLibs", abi)
      refute_path_exists File.join(folder, "libfledgeext.so")
      dynamic = Open3.capture2(readelf, "-h", "-d", "--dyn-syms", "-lW", File.join(folder, "libfledgeext.rusty.rusty.so")).first
      assert_match(/\d+ FUNC\s+GLOBAL\s+DEFAULT\s+\d+ Init_rusty$/, dynamic, "#{abi}: dln finds Init_rusty")
      assert_includes dynamic, "Shared library: [libruby.so]", "#{abi}: Ruby is the runtime's"
      alignments = dynamic.lines.grep(/\A\s*LOAD\s/).map { |line| Integer(line.split.last) }
      assert_operator alignments.min, :>=, 16_384, "#{abi}: aligned for 16 KB pages"
      [abi, dynamic[/Machine:\s+(.+)$/, 1] == machine]
    end
    assert_equal({ "arm64-v8a" => true, "x86_64" => true }, machines)
    assert_equal "arm64-v8a\tlibfledgeext.rusty.rusty.so\tapp/gems/rusty/lib/rusty/rusty.so\n" \
      "x86_64\tlibfledgeext.rusty.rusty.so\tapp/gems/rusty/lib/rusty/rusty.so\n",
      File.readlines(File.join(project, "fledge", "fledge.links")).grep(/\tlibfledgeext\./).join
  end

  # fledge android project ships a C and C++ extension as a file: each
  # ABI's shared object is a native library of the package, which the
  # installer extracts, and fledge.links names the path in the app's
  # Ruby where a desktop has the file, which the runtime links to it as
  # the app starts. No library named libfledgeext.so is among them, and no
  # Ruby file stands at the extension's path.
  def test_fledge_android_project_ships_an_extension_as_a_native_library_linked_from_its_path
    runtimes = real_runtimes("android")
    ndk = android_ndk

    project = build_example("android", "native_phone", runtimes, "NativePhone-android")

    readelf = File.join(ndk.bin, "llvm-readelf")
    machines = { "arm64-v8a" => "AArch64", "x86_64" => "Advanced Micro Devices X86-64" }.to_h do |abi, machine|
      folder = File.join(project, "src", "main", "jniLibs", abi)
      refute_path_exists File.join(folder, "libfledgeext.so")
      library = File.join(folder, "libfledgeext.adder.adder.so")
      dynamic = Open3.capture2(readelf, "-h", "-d", "--dyn-syms", library).first
      assert_match(/ Init_adder$/, dynamic, "#{abi}: the extension keeps its Init function")
      [abi, dynamic[/Machine:\s+(.+)$/, 1] == machine]
    end
    assert_equal({ "arm64-v8a" => true, "x86_64" => true }, machines)
    assert_equal "arm64-v8a\tlibfledgeext.adder.adder.so\tapp/gems/adder/lib/adder/adder.so\n" \
      "x86_64\tlibfledgeext.adder.adder.so\tapp/gems/adder/lib/adder/adder.so\n",
      File.readlines(File.join(project, "fledge", "fledge.links")).grep(/\tlibfledgeext\./).join,
      "the extension's links, beside those of the gems' commands"
    refute_path_exists File.join(project, "fledge", "app", "gems", "adder", "lib", "adder", "adder.rb")
    activity = File.read(File.join(project, "src", "main", "java", "org", "setdef", "fledge", "host", "MainActivity.java"))
    refute_includes activity, "loadLibrary"
  end

  # test/fixtures/ffi_library_phone's gem, glaze, builds a library for
  # Fiddle from a Rakefile, with kiln, which the Rakefile requires,
  # compiled for this computer: the library is a native library of the
  # app's own in each ABI, built for that ABI, stripped, and aligned for
  # 16 KB pages, linked from the path in the gem where glaze's Ruby looks
  # for it.
  def test_fledge_android_project_ships_the_libraries_for_ffi_that_rakefiles_build
    runtimes = real_runtimes("android")
    ndk = android_ndk

    project = build_example("android", "ffi_library_phone", runtimes, "FfiLibraryPhone-android")

    readelf = File.join(ndk.bin, "llvm-readelf")
    names = %w[libfledgeffi.glaze.ext.glaze.ARCH-linux.libglaze_ext.so]
    machines = { "arm64-v8a" => "aarch64", "x86_64" => "x86_64" }.to_h do |abi, arch|
      read = names.map do |name|
        library = File.join(project, "src", "main", "jniLibs", abi, name.sub("ARCH", arch))
        elf = Open3.capture2(readelf, "-h", "-lW", "-S", library).first
        alignments = elf.lines.grep(/\A\s*LOAD\s/).map { |line| Integer(line.split.last) }
        assert_operator alignments.min, :>=, 16_384, "#{abi}: #{name} aligned for 16 KB pages"
        refute_match(/\.symtab/, elf, "#{abi}: #{name} stripped")
        elf[/Machine:\s+(.+)$/, 1]
      end
      [abi, read.uniq]
    end
    assert_equal({ "arm64-v8a" => ["AArch64"], "x86_64" => ["Advanced Micro Devices X86-64"] }, machines)
    # kiln's own extension is a file too, with lines of its own.
    links = File.readlines(File.join(project, "fledge", "fledge.links")).map { |line| line.chomp.split("\t") }
      .select { |_, name, _| name.start_with?("libfledgeffi.") }
    gems = %r{\Alib/ruby/gems/[^/]+/gems/}
    assert_equal [
      ["arm64-v8a", "libfledgeffi.glaze.ext.glaze.aarch64-linux.libglaze_ext.so", "glaze-1.0.0/ext/glaze/aarch64-linux/libglaze_ext.so"],
      ["x86_64", "libfledgeffi.glaze.ext.glaze.x86_64-linux.libglaze_ext.so", "glaze-1.0.0/ext/glaze/x86_64-linux/libglaze_ext.so"],
    ], links.map { |abi, name, path| [abi, name, path.sub(gems, "")] }
    assert(links.all? { |_, _, path| path.match?(gems) }, links.inspect)
    # Its library is C, so the app carries no C++ runtime and no
    # notice of one.
    assert_empty Dir.glob(File.join(project, "src", "main", "jniLibs", "*", "libc++_shared.so"))
    refute_path_exists File.join(project, "fledge", "notices", "libc++_shared.txt")
  end

  # On iOS, test/fixtures/ffi_library_phone's library, glaze's, is a
  # framework of its own, a dynamic library for each slice whose install
  # name is the framework's, which the project embeds and does not link,
  # and a link at the path where glaze's Ruby looks for it leads to the
  # framework in the built app. The object file the Rakefile left beside
  # it is not in the app.
  def test_fledge_ios_project_embeds_each_library_for_ffi_that_a_rakefile_builds_as_a_framework
    runtimes = real_runtimes("ios")

    project = build_example("ios", "ffi_library_phone", runtimes, "FfiLibraryPhone-ios")

    names = %w[fledgeffi.glaze.ext.glaze.aarch64-darwin.libglaze-ext.bundle]
    names.each do |name|
      read = { "ios-arm64" => "IOS", "ios-arm64-simulator" => "IOSSIMULATOR" }.map do |slice, platform|
        binary = File.join(project, "Frameworks", "#{name}.xcframework", slice, "#{name}.framework", name)
        kind = Open3.capture2("xcrun", "otool", "-hv", binary).first.lines.last.split[4]
        built = Open3.capture2("xcrun", "vtool", "-show-build", binary).first[/platform (\S+)/, 1]
        id = Open3.capture2("xcrun", "otool", "-D", binary).first.lines.last.strip
        info = JSON.parse(Open3.capture2("plutil", "-convert", "json", "-o", "-", File.join(File.dirname(binary), "Info.plist")).first)
        [kind, built == platform, id, info.values_at("CFBundleExecutable", "CFBundlePackageType")]
      end
      assert_equal [["DYLIB", true, "@rpath/#{name}.framework/#{name}", [name, "FMWK"]]] * 2, read, name
    end
    root = File.join(project, "fledge")
    installed = Dir.glob(File.join(root, "lib", "ruby", "gems", "*", "gems")).first.to_s
    {
      "glaze-1.0.0/ext/glaze/aarch64-darwin/libglaze_ext.bundle" => names[0],
    }.each do |path, name|
      at = File.join(installed, path)
      assert_equal "/App.app/Frameworks/#{name}.framework/#{name}",
        File.expand_path(File.readlink(at), File.dirname(at).sub(root, "/App.app/fledge")), path
    end
    refute_path_exists File.join(installed, "glaze-1.0.0", "ext", "glaze", "aarch64-darwin", "glaze.o")
    assert_empty(Dir.glob("**/*", base: root).select { |path| Fledge::MobileProject::IOS.mach_o?(File.join(root, path)) })
    spec = File.read(File.join(project, "fledge-spec.yml"))
    names.each { |name| assert_includes spec, "- framework: Frameworks/#{name}.xcframework\n        embed: true\n        link: false" }
  end

  # Each of Ruby's extensions is an XCFramework in the app's project,
  # put together from the index the runtime's build had Xcode write for
  # it, which is what xcodebuild -create-xcframework makes of the same
  # frameworks, file for file.
  private def assert_rubys_extensions_are_what_xcode_makes(project)
    indexes = Dir.glob("*.plist", base: File.join(project, "FledgeRuby.xcframework", "fledge.xcframeworks")).sort
    assert_operator indexes.size, :>, 90, "the runtime indexes every one of Ruby's extensions"
    indexes.each do |index|
      name = File.basename(index, ".plist")
      assert_equal File.binread(File.join(project, "FledgeRuby.xcframework", "fledge.xcframeworks", index)),
        File.binread(File.join(project, "Frameworks", "#{name}.xcframework", "Info.plist")), name
    end
    name = "outfittedrubyext.etc.bundle"
    placed = File.join(project, "Frameworks", "#{name}.xcframework")
    made = File.join(@dir, "made", "#{name}.xcframework")
    frameworks = %w[ios-arm64 ios-arm64-simulator].flat_map { |slice| ["-framework", File.join(placed, slice, "#{name}.framework")] }
    _, status = Open3.capture2e("xcodebuild", "-create-xcframework", *frameworks, "-output", made)
    assert status.success?, "xcodebuild -create-xcframework"
    difference, = Open3.capture2e("diff", "-r", "-x", "Info.plist", made, placed)
    assert_empty difference
    assert_equal xcframework_index(made), xcframework_index(placed)
  end

  # An XCFramework's Info.plist as a Hash, with AvailableLibraries in
  # the order of their identifiers: xcodebuild -create-xcframework lists
  # the libraries in an order that differs from one run to the next
  # (issue 76), and Xcode finds each by its LibraryIdentifier, so the
  # order is no part of what the two indexes say.
  private def xcframework_index(xcframework)
    json, status = Open3.capture2e("plutil", "-convert", "json", "-o", "-", File.join(xcframework, "Info.plist"))
    assert status.success?, json
    index = JSON.parse(json)
    index.merge("AvailableLibraries" => index.fetch("AvailableLibraries").sort_by { |library| library.fetch("LibraryIdentifier") })
  end

  # An app with each kind of extension (C, a Rakefile's, CMake's with
  # C++, and Rust's) builds for Android with a space in the path of the
  # NDK, of the project, of the output folder, and of the temporary
  # folder, and no path of the build's is in the app.
  def test_fledge_android_project_builds_every_kind_of_extension_with_a_space_in_every_folder
    runtimes = real_runtimes("android")
    ndk = android_ndk
    rust_targets("android", %w[aarch64-linux-android x86_64-linux-android])
    android_missing("test/fixtures/cmake_phone needs CMake on the PATH") unless system("cmake", "--version", out: File::NULL, err: File::NULL)
    top = spaced_folder
    link_folder(ndk.root, sdk = File.join(top, "Android Sdk"))
    FileUtils.mkdir_p(temporary = File.join(top, "my tmp"))

    libraries = %w[native_phone rake_phone cmake_phone rust_phone].to_h do |name|
      FileUtils.cp_r(File.expand_path("../../test/fixtures/#{name}", __dir__), app = File.join(top, "my #{name}"))
      env = ENV.to_h.merge("FLEDGE_RUNTIME_DIR" => runtimes, "XDG_CACHE_HOME" => File.join(@dir, "cache"), "ANDROID_NDK_ROOT" => sdk)
      err = StringIO.new
      out = File.join(top, "my dist", name)
      status = with_temporary_folder(temporary) do
        Fledge::CLI::Build.new(out: StringIO.new, err:, env:, phone: android).call(["-o", out, app])
      end

      assert_equal 0, status, err.string
      assert_no_build_path(out)
      [name, Dir.glob("*/src/main/jniLibs/x86_64/libfledgeext.*.so", base: out).map { |path| File.basename(path) }.sort]
    end

    assert_equal({
      "native_phone" => ["libfledgeext.adder.adder.so"],
      "rake_phone" => ["libfledgeext.rakesum.adler.adler_ext.so", "libfledgeext.rakesum.fletcher.fletcher_ext.so"],
      "cmake_phone" => ["libfledgeext.tally.tally.so"],
      "rust_phone" => ["libfledgeext.rusty.rusty.so"],
    }, libraries)
  end

  # No file of the project in +out+ names the test's folder, or a private
  # folder of a build's (Fledge::MobileExtensions::SpacelessNames).
  private def assert_no_build_path(out)
    named = Dir.glob("**/*", File::FNM_DOTMATCH, base: out).map { |path| File.join(out, path) }.select { |path| File.file?(path) }
      .select { |path| File.binread(path).match?(Regexp.union(@dir.b, %r{/fledge-(?:\d{8}-|\h{16})})) }

    assert_empty named, "these files name a folder of the build's"
  end

  # Writes test/fixtures/+name+'s project for +phone+ with fledge PHONE project, from
  # the runtimes in +runtimes+, and returns the project's folder, named
  # +project+.
  def build_example(phone, name, runtimes, project)
    out = StringIO.new
    err = StringIO.new
    env = ENV.to_h.merge("FLEDGE_RUNTIME_DIR" => runtimes, "XDG_CACHE_HOME" => File.join(@dir, "cache"))
    status = Fledge::CLI::Build.new(out:, err:, env:, phone: Fledge::MobilePlatform.find(phone)).call(["-o", File.join(@dir, "dist"), File.expand_path("../../test/fixtures/#{name}", __dir__)])

    assert_equal 0, status, err.string
    File.join(@dir, "dist", project)
  end

  # test/fixtures/+name+, locked to the gems the runtime in +runtimes+
  # carries (CarriedGems).
  private def carried(name, runtimes)
    CarriedGems.fixture(File.expand_path("../../test/fixtures/#{name}", __dir__), runtime: MobileParity.desktop_runtime(runtimes), into: File.join(@dir, "carried"))
  end

  # Skips unless this computer's Rust has the standard library of each
  # of +targets+, the Rust targets of the phone +name+, as rustup target
  # add installs it.
  def rust_targets(name, targets)
    targets.each do |target|
      Fledge::MobileExtensions::Rust.check(target, gem: "test/fixtures/rust_phone's rusty", env: ENV.to_h)
    rescue Fledge::Error => e
      missing(name, e.message)
    end
  end
end
