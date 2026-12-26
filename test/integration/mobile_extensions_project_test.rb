# frozen_string_literal: true

require_relative "../test_helper"
require "open3"
require "stringio"
require_relative "../support/android"
require_relative "../support/ios"
require_relative "../support/phone_builds"
require_relative "../support/xcode_project"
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
  include XcodeProjectFile

  # fledge ios project ships native_phone's C and C++ extension as a
  # library the build phase makes a framework of, as it does each of
  # Ruby's own extensions: each slice's is the dynamic library mkmf
  # links, for that slice's platform, against the runtime's Ruby, and it
  # exports its own Init function, which Ruby's dln looks up, with a line
  # of the slice's list for the path where a desktop has the file, so
  # that lib/adder.rb's require_relative finds it there. Nothing is linked
  # into the app or registered, and no Ruby file stands at the
  # extension's path.
  def test_fledge_ios_project_ships_a_c_extension_as_a_library_listed_at_its_path
    runtimes = real_runtimes("ios")
    project = build_example("ios", "native_phone", runtimes, "NativePhone-ios")

    name = "fledgeext.adder.adder.bundle"
    gem = File.join(project, "fledge", "app", "gems", "adder", "lib", "adder")
    refute_path_exists File.join(gem, "adder.rb")
    refute_path_exists File.join(gem, "adder.bundle")
    pbxproj = File.read(File.join(project, "NativePhone.xcodeproj", "project.pbxproj"))
    refute_includes pbxproj, "FledgeExtensions"
    assert_equal ["$(inherited)", "-Wl,-stack_size,0x4000000"], xcode_settings(pbxproj, "NativePhone").fetch("Debug").fetch("OTHER_LDFLAGS"),
      "the library links the C++ runtime itself"
    assert_ios_library(project, name, "app/gems/adder/lib/adder/adder.bundle", "_Init_adder")
    marks = Dir.glob(File.join(project, "fledge", "lib", "ruby", "gems", "*", "**", "gem.build_complete"))
    assert_empty marks, "a path gem needs no mark, as on a desktop"
  end

  # test/fixtures/rust_phone's gem has a Rust extension, whose extconf.rb
  # calls create_rust_makefile from rb_sys, the fixtures' stand-in for
  # rb-sys's: rb_sys is found among the app's gems, and for iOS the
  # extension is the shared library Cargo makes on a desktop, a framework
  # the build phase makes a framework of, as an extension mkmf makes is:
  # rustc links each slice's binary with Xcode's clang, for that slice's
  # platform, against the runtime's Ruby, and it exports its own Init
  # function, which Ruby's dln looks up, and looks up no symbol in
  # whatever image defines it. The slice's list has a line for the path
  # where a desktop has the file. Nothing is
  # linked into the app or registered, and no Ruby file stands at the
  # extension's path.
  def test_fledge_ios_project_ships_a_rust_extension_as_a_library_listed_at_its_path
    runtimes = real_runtimes("ios")
    rust_targets("ios", %w[aarch64-apple-ios aarch64-apple-ios-sim])
    project = build_example("ios", "rust_phone", runtimes, "RustPhone-ios")

    name = "fledgeext.rusty.rusty.bundle"
    gem = File.join(project, "fledge", "app", "gems", "rusty", "lib", "rusty")
    refute_path_exists File.join(gem, "rusty.rb")
    refute_path_exists File.join(gem, "rusty.bundle")
    assert_ios_library(project, name, "app/gems/rusty/lib/rusty/rusty.bundle", "_Init_rusty")
    %w[ios-arm64 ios-arm64-simulator].each do |slice|
      binary = File.join(project, "Libraries", slice, name)
      assert_empty Open3.capture2("xcrun", "nm", "-m", "-u", binary).first.lines.grep(/dynamically looked up/),
        "#{slice}: no symbol is looked up in whatever image defines it"
    end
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
  # library of its own for each slice, which the build phase makes a
  # framework of, with a line of the slice's list for the path where
  # glaze's Ruby looks for it. The object file the Rakefile left beside
  # it is not in the app, and no other Mach-O file is.
  def test_fledge_ios_project_lists_each_library_for_ffi_that_a_rakefile_builds
    runtimes = real_runtimes("ios")

    project = build_example("ios", "ffi_library_phone", runtimes, "FfiLibraryPhone-ios")

    name = "fledgeffi.glaze.ext.glaze.aarch64-darwin.libglaze-ext.bundle"
    root = File.join(project, "fledge")
    installed = Dir.glob(File.join(root, "lib", "ruby", "gems", "*", "gems")).first.to_s
    path = File.join(installed.delete_prefix("#{root}/"), "glaze-1.0.0/ext/glaze/aarch64-darwin/libglaze_ext.bundle")
    assert_ios_library(project, name, path)
    refute_path_exists File.join(root, path)
    refute_path_exists File.join(installed, "glaze-1.0.0", "ext", "glaze", "aarch64-darwin", "glaze.o")
    assert_empty(Dir.glob("**/*", base: root).select { |file| Fledge::MobileProject::IOS.mach_o?(File.join(root, file)) })
  end

  # Each slice of +project+ holds the library +name+, a dynamic library
  # for that slice's platform that links the runtime's Ruby and, when
  # +symbol+ is given, exports it, and lists it at +path+.
  private def assert_ios_library(project, name, path, symbol = nil)
    { "ios-arm64" => "IOS", "ios-arm64-simulator" => "IOSSIMULATOR" }.each do |slice, platform|
      binary = File.join(project, "Libraries", slice, name)
      assert_equal "DYLIB", Open3.capture2("xcrun", "otool", "-hv", binary).first.lines.last.split[4], slice
      held = File.binread(binary)
      [Dir.home, File.realpath(Dir.tmpdir)].each { |mine| refute_includes held, mine, "#{slice}: the library tells of the Mac that compiled it" }
      assert_equal platform, Open3.capture2("xcrun", "vtool", "-show-build", binary).first[/platform (\S+)/, 1], slice
      if symbol
        assert_includes Open3.capture2("xcrun", "otool", "-L", binary).first, "@rpath/OutfittedRuby.framework/OutfittedRuby", "#{slice}: Ruby is the runtime's"
        assert_includes Open3.capture2("xcrun", "nm", "-g", "-U", "-j", binary).first.split, symbol, "#{slice}: dln finds #{symbol}"
      end
      assert_includes File.readlines(File.join(project, "Libraries", slice, "fledge.links"), chomp: true), "#{name}\t#{path}", slice
    end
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

  # Writes test/fixtures/+name+'s project, locked to the gems the runtimes
  # carry (#carried), for +phone+ with fledge PHONE project, from the runtimes
  # in +runtimes+, and returns the project's folder, named +project+.
  def build_example(phone, name, runtimes, project)
    out = StringIO.new
    err = StringIO.new
    env = ENV.to_h.merge("FLEDGE_RUNTIME_DIR" => runtimes, "XDG_CACHE_HOME" => File.join(@dir, "cache"))
    status = Fledge::CLI::Build.new(out:, err:, env:, phone: Fledge::MobilePlatform.find(phone)).call(["-o", File.join(@dir, "dist"), carried(name, runtimes)])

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
