# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/gems"

# Native gems on phones: which extensions Fledge compiles, how the
# registration unit and the link flags are written, and where an
# Android NDK is found. test/integration/mobile_extensions_build_test.rb
# compiles a real gem for every target of a phone, with the real mobile
# runtimes and tools where this computer has them.
class MobileExtensionsTest < Minitest::Test
  # The folder by its long names, as Dir.glob names what it finds in it
  # (Fledge::LongPath), where Windows' TMP names it by an 8.3 name.
  def setup
    @dir = Fledge::LongPath.of(Dir.mktmpdir)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def native_gem(name: "native", extensions: ["ext/native/extconf.rb"], dependencies: {}, files: nil)
    files ||= extensions.to_h { |path| [path, "# #{path}\n"] }.merge("lib/#{name}.rb" => "")
    gem = FakeGem.build(@dir, name, "1.0.0", extensions:, files:, dependencies:)
    [
      Fledge::LockedGem.new(name:, version: "1.0.0", platform: "ruby", remote: "https://rubygems.org/", sha256: nil, credentials: nil),
      Fledge::GemPackage.new(gem.path),
]
  end

  def ios = Fledge::MobilePlatform.find("ios")
  def android = Fledge::MobilePlatform.find("android")

  # SHIM wraps mkmf's create_makefile over SHARED_LINK's, so an
  # extconf.rb's create_makefile runs both and mkmf's, whether the
  # extension links in (its Init function renamed) or is built as a file
  # (FLEDGE_SHARED), and reports where it ran. This computer's Ruby and
  # rbconfig.rb stand in for a phone's: nothing here compiles.
  def test_the_shim_runs_mkmfs_create_makefile_for_an_extension_linked_in_or_built_as_a_file
    shim = File.join(@dir, "shim.rb")
    File.write(shim, Fledge::MobileExtensions::SHIM)
    { "linked" => {}, "file" => { "FLEDGE_SHARED" => "1", "FLEDGE_LIBRUBYARG" => "-lruby", "FLEDGE_DLDFLAGS" => "-Wl,-z,now" } }.each do |name, shared|
      folder = File.join(@dir, name)
      FileUtils.mkdir_p(folder)
      File.write(File.join(folder, "probe.c"), "void Init_probe(void) {}\n")
      File.write(File.join(folder, "extconf.rb"), "require \"mkmf\"\ncreate_makefile(\"probe/probe\")\n")
      env = { "RUBYOPT" => nil, "RUBYLIB" => nil, "FLEDGE_INIT" => "Init_fledge_0", "FLEDGE_REPORT" => File.join(folder, "report.json"), **shared }

      output, status = Open3.capture2e(env, RbConfig.ruby, "--disable-gems", "-r", shim, "extconf.rb", chdir: folder)

      assert status.success?, "#{name}: #{output}"
      assert_equal ["probe/probe"], JSON.parse(File.read(File.join(folder, "report.json"))).map { |report| report.fetch("feature") }
      makefile = File.read(File.join(folder, "Makefile"))
      assert_equal shared.empty?, makefile.include?("-DInit_probe=Init_fledge_0"), "#{name}: the Init function's name"
      assert_equal !shared.empty?, makefile.include?("-Wl,-z,now"), "#{name}: SHARED_LINK's flags"
    end
  end

  def test_an_extconf_extension_is_one_fledge_compiles
    gem, package = native_gem

    assert_empty Fledge::MobileExtensions.problems(gem, package, ios, Fledge::Platform.find("arm64-darwin"))
    assert_empty Fledge::MobileExtensions.problems(gem, package, android, Fledge::Platform.find("x86_64-linux"))
  end

  # RubyGems runs Rake for a Rakefile or an mkrf_conf script
  # (Gem::Ext::Builder#builder_for), and Fledge runs that builder aimed
  # at the phone (Fledge::MobileExtensions::RubyGemsBuild).
  def test_an_extension_rake_builds_is_one_fledge_compiles
    %w[ext/native/Rakefile ext/native/rakefile.rb ext/native/mkrf_conf.rb].each do |builder|
      gem, package = native_gem(extensions: [builder])

      assert_empty Fledge::MobileExtensions.problems(gem, package, ios, Fledge::Platform.find("arm64-darwin")), builder
      assert_empty Fledge::MobileExtensions.problems(gem, package, android, Fledge::Platform.find("x86_64-linux")), builder
    end
  end

  # As RubyGems' own choice, an extconf or a configure in the path comes
  # before a Rakefile.
  def test_rake_builds_what_rubygems_gives_rake
    assert Fledge::MobileExtensions.rake?("ext/digest/Rakefile")
    assert Fledge::MobileExtensions.rake?("ext/mkrf_conf.rb")
    refute Fledge::MobileExtensions.rake?("ext/rakefile_extconf.rb")
    refute Fledge::MobileExtensions.rake?("ext/configure/Rakefile")
    refute Fledge::MobileExtensions.rake?("ext/native/CMakeLists.txt")
  end

  def test_any_other_way_to_build_an_extension_is_refused_by_gem_and_by_what_to_do
    %w[CMakeLists.txt configure Cargo.toml].each do |builder|
      gem, package = native_gem(extensions: [builder])

      problems = Fledge::MobileExtensions.problems(gem, package, ios, Fledge::Platform.find("arm64-darwin"))

      assert_equal 1, problems.size, builder
      assert_includes problems.first, "native 1.0.0 has an extension built by #{builder}"
      assert_includes problems.first, "an extconf.rb or a Rakefile"
      assert_includes problems.first, 'gem "native", platforms: [...]'
    end
  end

  # An extconf.rb that writes rb-sys's Makefile is compiled for a phone as
  # any other: Cargo builds a static library (MobileExtensions::Rust).
  def test_a_rust_extension_through_rb_sys_is_one_fledge_compiles
    gem, package = native_gem(name: "oxide", dependencies: { "rb_sys" => ">= 0" })

    assert_empty Fledge::MobileExtensions.problems(gem, package, ios, Fledge::Platform.find("arm64-darwin"))
    assert_empty Fledge::MobileExtensions.problems(gem, package, android, Fledge::Platform.find("x86_64-linux"))
  end

  # Cargo's target for each target of a phone, which the runtime's
  # targets name by an XCFramework slice or an Android Ruby architecture.
  def test_each_phone_target_has_rusts_own_target
    assert_equal %w[aarch64-apple-ios aarch64-apple-ios-sim aarch64-linux-android x86_64-linux-android],
      %w[ios-arm64 ios-arm64-simulator aarch64-linux-android x86_64-linux-android].map { |name| Fledge::MobileExtensions::Rust.triple(name) }
    assert_raises(Fledge::Error) { Fledge::MobileExtensions::Rust.triple("arm64-darwin") }
  end

  # An iOS slice aims Cargo and rustc at Rust's target for it, with the
  # deployment target of the runtime's triple, bindgen alone at the
  # slice's SDK, and rb-sys at iOS, the system Rust names.
  def test_rust_for_an_ios_slice_takes_its_target_deployment_target_and_sdk
    environment = Fledge::MobileExtensions::Rust.ios("ios-arm64-simulator", triple: "arm64-apple-ios15.0-simulator", sysroot: "/Xcode/Sim.sdk")

    assert_equal({
      "CARGO_BUILD_TARGET" => "aarch64-apple-ios-sim",
      "IPHONEOS_DEPLOYMENT_TARGET" => "15.0",
      "BINDGEN_EXTRA_CLANG_ARGS_aarch64_apple_ios_sim" => "-isysroot /Xcode/Sim.sdk",
      "FLEDGE_RUST_TARGET_OS" => "ios",
    }, environment)
  end

  # An Android ABI gives the cc crate the NDK's compilers for the target
  # alone, and bindgen the NDK's own libclang, with its own headers, the
  # NDK's sysroot, and the target with the API level the compiler's name
  # holds, as the NDK's headers ask, so a build script compiled for this
  # computer keeps this computer's compilers.
  def test_rust_for_an_android_abi_takes_the_ndks_compilers_for_that_target_alone
    bin = "/ndk/toolchains/llvm/prebuilt/linux-x86_64/bin"
    resource = "/ndk/toolchains/llvm/prebuilt/linux-x86_64/lib/clang/21"
    environment = Fledge::MobileExtensions::Rust.android("x86_64-linux-android", bin:, cc: "#{bin}/x86_64-linux-android26-clang", resource:)

    assert_equal({
      "CARGO_BUILD_TARGET" => "x86_64-linux-android",
      "CC_x86_64_linux_android" => "#{bin}/x86_64-linux-android26-clang",
      "CXX_x86_64_linux_android" => "#{bin}/x86_64-linux-android26-clang++",
      "AR_x86_64_linux_android" => "#{bin}/llvm-ar",
      "LIBCLANG_PATH" => "/ndk/toolchains/llvm/prebuilt/linux-x86_64/lib",
      "BINDGEN_EXTRA_CLANG_ARGS_x86_64_linux_android" =>
        "--target=x86_64-linux-android26 --sysroot=/ndk/toolchains/llvm/prebuilt/linux-x86_64/sysroot -resource-dir #{resource}",
    }, environment)
  end

  # The native libraries rustc names for a static library link with it,
  # but on iOS those that are libSystem are left out: every iOS program
  # links libSystem already, and xcodebuild warns of a duplicate library
  # otherwise, which App Store archiving must not.
  def test_rusts_native_libraries_link_without_libsystem_on_ios
    printed = "-liconv -lSystem -lc -lm -lpthread"

    assert_equal ["-liconv"], Fledge::MobileExtensions::Rust.link_flags(printed, dir: @dir, apple: true)
    assert_equal %w[-ldl -llog -lunwind -lm -lc], Fledge::MobileExtensions::Rust.link_flags("-ldl -llog -lunwind -lm -lc", dir: @dir, apple: false)
  end

  # Without Rust, or without its standard library for the target, the
  # build says which target to add, naming the gem.
  def test_a_missing_rust_says_which_target_to_add
    error = assert_raises(Fledge::Error) do
      Fledge::MobileExtensions::Rust.check("aarch64-apple-ios", gem: "oxide 1.0.0", env: { "PATH" => @dir })
    end

    assert_includes error.message, "oxide 1.0.0 is a Rust extension"
    assert_includes error.message, "rustup target add aarch64-apple-ios"
  end

  def test_android_extensions_are_compiled_on_a_mac_or_linux_not_on_windows
    gem, package = native_gem

    problems = Fledge::MobileExtensions.problems(gem, package, android, Fledge::Platform.find("x64-mingw-ucrt"))

    assert_includes problems.first, "native 1.0.0 has an extension to compile for android, and Fledge compiles those on a Mac or Linux"
  end

  # A person who opens a file in a phone's project reads which command
  # wrote it, and that is the phone's own, whichever phone it is.
  def test_each_file_a_phone_writes_names_the_command_that_wrote_it
    [ios, android].each do |phone|
      command = "fledge #{phone.name} project"
      sources = [
        Fledge::MobileExtensions.registration_source([["a/a", "Init_fledge_0"]], phone:),
        Fledge::MobileExtensions::Stub.source("a/a", phone),
      ]

      sources.each { |source| assert_includes source, "Written by #{command}" }
    end
  end

  def test_the_toolchain_file_of_each_phone_names_the_command_that_wrote_it
    assert_includes Fledge::MobileExtensions::CMake.ios(triple: "arm64-apple-ios15.0", sysroot: "/s", cc: "cc", cxx: "c++"),
      "# Written by fledge ios project for one target"
    assert_includes Fledge::MobileExtensions::CMake.android(ndk: "/ndk", abi: "x86_64", compiler: "x86_64-linux-android26-clang"),
      "# Written by fledge android project for one target"
  end

  def test_the_compiler_wrapper_for_iOS_names_the_command_that_wrote_it
    assert_includes Fledge::MobileExtensions::RakeBuild::DYLIB, "# Written by fledge ios project: runs the compiler"
  end

  def test_the_registration_unit_registers_each_extension_from_a_constructor
    source = Fledge::MobileExtensions.registration_source([["greeter/greeter", "Init_fledge_0"], ["racc-like/cparse", "Init_fledge_1"]], phone: ios)

    assert_includes source, "#include <fledge_ruby.h>"
    assert_includes source, "extern void Init_fledge_0(void);"
    assert_includes source, "extern void Init_fledge_1(void);"
    assert_match(/__attribute__\(\(constructor\)\)\s+static void\s+fledge_register_extensions\(void\)/, source)
    assert_includes source, 'fledge_ruby_add_extension("greeter/greeter", Init_fledge_0)'
    assert_includes source, 'fledge_ruby_add_extension("racc-like/cparse", Init_fledge_1)'
  end

  # In an iOS app whose Ruby is FledgeRuby.framework, Xcode finds the
  # header by the framework's name, as every framework's headers are
  # found, where Android's include folder has it by its own.
  def test_the_registration_unit_includes_the_embedding_header_by_the_name_given
    source = Fledge::MobileExtensions.registration_source([["greeter/greeter", "Init_fledge_0"]], phone: ios, header: "FledgeRuby/fledge_ruby.h")

    assert_includes source, "#include <FledgeRuby/fledge_ruby.h>"
    refute_includes source, "#include <fledge_ruby.h>"
  end

  def test_a_feature_name_with_a_quote_cannot_break_out_of_the_registration_unit
    source = Fledge::MobileExtensions.registration_source([["a\"b\\c", "Init_fledge_0"]], phone: ios)

    assert_includes source, 'fledge_ruby_add_extension("a\\"b\\\\c", Init_fledge_0)'
  end

  # The gem's build folder is a folder of this computer, as in a real
  # build, so its relative paths resolve the same way on every system the
  # tests run on, Windows' drive letters included.
  def test_link_flags_keep_libraries_frameworks_and_the_gems_own_archives
    root = File.expand_path(@dir)
    flags = Fledge::MobileExtensions::Linking.link_flags("-lz -framework Security -L../vendor/lib ./libvendored.a -fno-common -lz -Wl,-rpath,. -lsqlite3",
      dir: File.join(root, "ext"))

    assert_equal ["-lz", "-Wl,-framework,Security", "-L#{File.join(root, 'vendor', 'lib')}", File.join(root, "ext", "libvendored.a"), "-lsqlite3"], flags
  end

  # SDL3's sdl3.pc names fifteen frameworks; each must stay a framework
  # once the flags of two extensions, or two slices, are merged.
  def test_each_framework_stays_whole_through_merging
    flags = Fledge::MobileExtensions::Linking.link_flags("-framework UIKit -Wl,-framework,Metal -weak_framework CoreHaptics -framework UIKit", dir: "/work")

    assert_equal ["-Wl,-framework,UIKit", "-Wl,-framework,Metal", "-Wl,-weak_framework,CoreHaptics"], flags
  end

  def report(archive, flags, cxx: false)
    Fledge::MobileExtensions::Report.new(feature: "x/x", init: "Init_fledge_0", archive:, flags:, cxx:)
  end

  # A static library an extconf.rb links, such as SDL3's libSDL3.a for one
  # iOS slice, is linked with that target's archives, never with the
  # flags every target of the project shares.
  def test_a_target_links_its_own_static_libraries_with_its_archives
    target = Fledge::MobileExtensions::Target.new(name: "ios-arm64", root: "/r", arch_dir: "/r/a", libdir: "/r", environment: {}, abi: nil)
    build = Fledge::MobileExtensions::Linking.target_build(target, [
      report("/w/x.a", ["/sdl/ios-arm64/lib/libSDL3.a", "-Wl,-framework,UIKit", "-lm"]),
      report("/w/y.a", ["-Wl,-framework,UIKit", "-lm"], cxx: true),
    ], libraries: [])

    assert_equal ["/w/x.a", "/sdl/ios-arm64/lib/libSDL3.a", "/w/y.a"], build.archives
    assert_equal ["-Wl,-framework,UIKit", "-lm"], build.flags
    assert build.cxx
  end

  # A static library an iOS extension's link takes from outside the gem
  # its build unpacked, as sdl_demo's takes the libSDL3.a its build
  # options name, by its path or as -l from a -L folder, is another's:
  # one in the gem, which the build makes for itself, is not, however
  # the gem's folder is spelled, and neither is a library for which the
  # folder holds a dynamic library or a stub too, which the linker takes
  # first.
  def test_the_static_libraries_an_extension_links_from_outside_its_gem_are_anothers
    gem = File.join(@dir, "work", "sdl_demo-1.0.0")
    outside = File.join(@dir, "sdl", "lib")
    FileUtils.mkdir_p([gem, outside])
    FileUtils.touch(%w[libSDL3.a libz.a libz.tbd].map { |name| File.join(outside, name) })
    flags = [File.join(outside, "libSDL3.a"), "#{File.realpath(gem)}/ext/libown.a", "#{gem}/vendor/libtwo.a", "-L#{outside}", "-lSDL3", "-lz", "-lm"]

    assert_equal [File.join(outside, "libSDL3.a")], Fledge::MobileExtensions::Linking.foreign_archives(flags, within: gem)
    assert_empty Fledge::MobileExtensions::Linking.foreign_archives(["-lm", "-Wl,-framework,UIKit"], within: gem)
  end

  # A static library from outside the gem gives way to the dynamic
  # library made of it wherever a Makefile's flags name it: by its path,
  # relative to the extension's folder or not, or by a -l that finds it.
  # Every other flag, a library of the gem's own among them, stays.
  def test_a_static_library_from_outside_the_gem_is_replaced_wherever_the_flags_name_it
    outside = File.join(@dir, "sdl", "lib")
    FileUtils.mkdir_p(outside)
    archive = File.join(outside, "libSDL3.a")
    FileUtils.touch(archive)
    libraries = { archive => File.join(@dir, "fledgelib.SDL3") }
    linking = Fledge::MobileExtensions::Linking

    assert_equal "./libown.a #{File.join(@dir, 'fledgelib.SDL3')} -lz",
      linking.substitute("./libown.a #{archive} -lz", libraries, dir: @dir)
    assert_equal File.join(@dir, "fledgelib.SDL3"), linking.substitute("sdl/lib/libSDL3.a", libraries, dir: @dir)
    assert_equal "-Lsdl/lib #{File.join(@dir, 'fledgelib.SDL3')} -lm", linking.substitute("-Lsdl/lib -lSDL3 -lm", libraries, dir: @dir)
  end

  # An Android extension built as a file keeps the NDK's static C++
  # runtime and unwinder to itself, and exports the rest of what it
  # links, its own static libraries too, as a desktop's mkmf leaves them.
  def test_an_android_extension_file_keeps_only_the_cpp_runtime_to_itself
    flags = Fledge::MobileExtensions::Targets::DLDFLAGS.split

    assert_includes flags, "-Wl,--exclude-libs,libc++_static.a:libc++abi.a:libunwind.a"
    assert_equal 1, flags.grep(/exclude-libs/).size
  end

  # Android loads native code only from the libraries its package holds,
  # so a shared library an extension links from its own folders, such as
  # libSDL3.so, goes into the package beside libfledgeext.so; the NDK's
  # own libraries, which the system has, do not.
  def test_the_shared_libraries_an_extension_links_from_its_folders_are_found
    lib = File.join(@dir, "sdl", "lib")
    FileUtils.mkdir_p(lib)
    FileUtils.touch([File.join(lib, "libSDL3.so"), File.join(lib, "libSDL3.a")])

    assert_equal [File.join(lib, "libSDL3.so")], Fledge::MobileExtensions::Linking.shared_libraries(["-L#{lib}", "-lSDL3", "-llog", "-lm"])
    assert_empty Fledge::MobileExtensions::Linking.shared_libraries(["-llog", "-lm"])
  end

  def test_the_shared_libraries_an_extension_links_go_beside_its_library
    lib = File.join(@dir, "sdl", "lib")
    jni = File.join(@dir, "src", "main", "jniLibs", "x86_64")
    FileUtils.mkdir_p([lib, jni])
    File.write(File.join(lib, "libSDL3.so"), "ELF")

    copied = Fledge::MobileExtensions::Linking.carry_shared_libraries(["-L#{lib}", "-lSDL3", "-llog"], into: jni)

    assert_equal [File.join(jni, "libSDL3.so")], copied
    assert_equal "ELF", File.read(File.join(jni, "libSDL3.so"))
  end

  # The ffi gem's extconf.rb appends to the Makefile mkmf wrote a makefile
  # that adds the libffi it builds to LOCAL_LIBS, which the extension's
  # shared library links on a desktop, so a phone's link must take it
  # too. Make reads the value from the whole Makefile, quotes and all,
  # and builds nothing. Fledge compiles a phone's extensions only on a
  # Mac or Linux, so this make is never MSYS2's, whose $(shell pwd)
  # names a folder by a POSIX path Ruby on Windows cannot read.
  def test_what_a_makefile_adds_to_local_libs_after_mkmf_is_linked
    skip "Fledge compiles a phone's extensions on a Mac or Linux, never with Windows' make" if Gem.win_platform?

    File.write(File.join(@dir, "Makefile"), <<~MAKE)
      LOCAL_LIBS = ./libown.a
      all:
      \tfalse
      include extra.mk
    MAKE
    File.write(File.join(@dir, "extra.mk"), "BUILD_DIR = $(shell pwd)\nLOCAL_LIBS += \"$(BUILD_DIR)/libffi-x\"/.libs/libffi_convenience.a\n")

    libs = Fledge::MobileExtensions::Linking.local_libs({}, @dir)

    here = File.realpath(@dir)
    assert_equal %(./libown.a "#{here}/libffi-x"/.libs/libffi_convenience.a), libs
    assert_equal [File.join(@dir, "libown.a"), "#{here}/libffi-x/.libs/libffi_convenience.a"],
      Fledge::MobileExtensions::Linking.link_flags(libs, dir: @dir)
  end

  def test_a_makefile_make_cannot_read_is_an_error_naming_its_folder
    File.write(File.join(@dir, "Makefile"), "include missing.mk\n")

    error = assert_raises(Fledge::Error) { Fledge::MobileExtensions::Linking.local_libs({}, @dir) }
    assert_includes error.message, "make could not read the Makefile in #{@dir}"
  end

  # A C extension over a C++ library names the C++ runtime as it must on
  # a desktop, -lc++ on a Mac and -lstdc++ on Linux. Neither is the
  # runtime a phone's link takes (on Android, -lc++ is libc++_shared.so,
  # which the package does not carry), so the name marks the extension
  # as C++ and Fledge links each phone's C++ runtime itself.
  def test_the_cpp_runtime_an_extconf_names_marks_its_extension_as_cpp
    assert_equal ["-lm"], Fledge::MobileExtensions::Linking.link_flags("-lc++ -lstdc++ -lm", dir: "/work")
    assert Fledge::MobileExtensions::Linking.cxx_runtime?("-lstdc++ -lm")
    assert Fledge::MobileExtensions::Linking.cxx_runtime?("/work/libtally.a -lc++")
    refute Fledge::MobileExtensions::Linking.cxx_runtime?("-lc++abi -lm /work/libc++.a")
  end

  # CMake reads a toolchain file from CMAKE_TOOLCHAIN_FILE in the
  # environment when a build folder is new: for an iOS slice,
  # CMake's own iOS support, aimed at the slice's SDK, processor, and
  # deployment target with Xcode's compilers.
  def test_an_ios_slice_toolchain_file_aims_cmake_at_the_slice
    text = Fledge::MobileExtensions::CMake.ios(triple: "arm64-apple-ios15.0-simulator", sysroot: "/Xcode/iPhoneSimulator.sdk",
      cc: "/Xcode/clang", cxx: "/Xcode/clang++")

    assert_includes text, "set(CMAKE_SYSTEM_NAME iOS)"
    assert_includes text, 'set(CMAKE_OSX_SYSROOT "/Xcode/iPhoneSimulator.sdk")'
    assert_includes text, "set(CMAKE_OSX_ARCHITECTURES arm64)"
    assert_includes text, "set(CMAKE_OSX_DEPLOYMENT_TARGET 15.0)"
    assert_includes text, 'set(CMAKE_C_COMPILER "/Xcode/clang")'
    assert_includes text, 'set(CMAKE_CXX_COMPILER "/Xcode/clang++")'
    assert_includes text, 'set(CMAKE_OBJC_COMPILER "/Xcode/clang")'
    assert_includes text, 'set(CMAKE_OBJCXX_COMPILER "/Xcode/clang++")'
  end

  def test_a_triple_that_is_not_ios_has_no_ios_toolchain_file
    error = assert_raises(Fledge::Error) { Fledge::MobileExtensions::CMake.ios(triple: "arm64-apple-macos11", sysroot: "/s", cc: "cc", cxx: "c++") }

    assert_includes error.message, "arm64-apple-macos11"
  end

  # For an Android ABI, the NDK's own toolchain file, given the ABI and
  # the API level the runtime was built for, as Gradle gives it.
  def test_an_android_toolchain_file_takes_the_ndks_with_the_abi_and_api_level
    text = Fledge::MobileExtensions::CMake.android(ndk: "/sdk/ndk/30", abi: "x86_64", compiler: "x86_64-linux-android26-clang")

    assert_includes text, "set(ANDROID_ABI x86_64)"
    assert_includes text, "set(ANDROID_PLATFORM android-26)"
    assert_includes text, 'include("/sdk/ndk/30/build/cmake/android.toolchain.cmake")'
  end

  # The shared C++ runtime, which every other C++ library of the app
  # links, unless the gem's own build names another, and before the
  # NDK's file, which would otherwise choose the static one.
  def test_an_android_toolchain_file_takes_the_shared_cpp_runtime_unless_the_build_names_one
    text = Fledge::MobileExtensions::CMake.android(ndk: "/sdk/ndk/30", abi: "x86_64", compiler: "x86_64-linux-android26-clang")

    assert_includes text, "if(NOT DEFINED ANDROID_STL)\n  set(ANDROID_STL c++_shared)\nendif()\n"
    assert_operator text.index("ANDROID_STL"), :<, text.index("include(")
  end

  # A toolchain file says what wrote it and why CMake reads it, and
  # cites no record of Fledge's own, which its reader does not have.
  def test_a_toolchain_file_says_what_wrote_it_and_cites_no_record
    files = [
      Fledge::MobileExtensions::CMake.ios(triple: "arm64-apple-ios15.0", sysroot: "/s", cc: "cc", cxx: "c++"),
      Fledge::MobileExtensions::CMake.android(ndk: "/sdk/ndk/30", abi: "x86_64", compiler: "x86_64-linux-android26-clang"),
    ]

    files.each do |text|
      assert_match(/\A# Written by fledge (?:ios|android) project for one target of a phone/, text)
      refute_match(/ADR/, text)
    end
  end

  def test_a_path_in_a_toolchain_file_stays_one_cmake_string
    text = Fledge::MobileExtensions::CMake.android(ndk: '/my "ndk" $HOME\\x', abi: "x86_64", compiler: "x86_64-linux-android26-clang")

    assert_includes text, 'include("/my \\"ndk\\" \\$HOME\\\\x/build/cmake/android.toolchain.cmake")'
  end

  # The variables CMake reads from the environment that would aim it at
  # this computer instead of the phone, or give it this computer's
  # flags, are not passed to an extconf.rb.
  def test_cmakes_own_variables_for_this_computer_do_not_reach_an_extconf
    %w[CMAKE_OSX_ARCHITECTURES OBJC OBJCXX OBJCFLAGS OBJCXXFLAGS CC CXX CFLAGS LDFLAGS SDKROOT].each do |name|
      assert_includes Fledge::MobileExtensions::FOREIGN, name
    end
  end

  def test_the_ndk_is_found_where_android_tools_keep_it
    sdk = File.join(@dir, "sdk")
    %w[27.3.13750724 30.0.14904198].each do |version|
      FileUtils.mkdir_p(File.join(sdk, "ndk", version, "toolchains", "llvm", "prebuilt", "linux-x86_64", "bin"))
      File.write(File.join(sdk, "ndk", version, "source.properties"), "Pkg.Revision = #{version}\n")
    end
    explicit = File.join(@dir, "r28")
    FileUtils.mkdir_p(File.join(explicit, "toolchains", "llvm", "prebuilt", "linux-x86_64", "bin"))

    assert_equal File.join(sdk, "ndk", "30.0.14904198"),
      Fledge::MobileExtensions::NDK.find({ "ANDROID_HOME" => sdk }, host: Fledge::Platform.find("x86_64-linux")).root
    assert_equal explicit, Fledge::MobileExtensions::NDK.find({ "ANDROID_NDK_ROOT" => explicit, "ANDROID_HOME" => sdk }, host: Fledge::Platform.find("x86_64-linux")).root
    assert_equal File.join(explicit, "toolchains", "llvm", "prebuilt", "linux-x86_64", "bin"),
      Fledge::MobileExtensions::NDK.new(explicit, host: Fledge::Platform.find("x86_64-linux")).bin
  end

  def test_a_missing_ndk_says_what_to_install_and_where_it_looked
    error = assert_raises(Fledge::Error) { Fledge::MobileExtensions::NDK.find({ "HOME" => @dir }, host: Fledge::Platform.find("x86_64-linux")) }

    assert_includes error.message, "fledge needs the Android NDK"
    refute_includes error.message, "fledge build", "fledge android project raises this too"
    assert_includes error.message, "ANDROID_NDK_ROOT"
    assert_includes error.message, "sdkmanager"
  end

  # A git gem's checkout is copied whole into a folder of the target's
  # own, which the copy makes along with the folders above it, and its
  # extension paths are relative to the gemspec's folder in it.
  def test_a_git_gems_source_is_copied_into_a_new_folder_of_the_targets
    checkout = File.join(@dir, "checkout")
    FileUtils.mkdir_p(File.join(checkout, "gems", "oxide", "ext", "oxide"))
    File.write(File.join(checkout, "gems", "oxide", "ext", "oxide", "extconf.rb"), "# extconf\n")
    File.write(File.join(checkout, "gems", "oxide", "oxide.gemspec"), <<~RUBY)
      Gem::Specification.new { |spec| spec.name = "oxide"; spec.version = "1.0.0"; spec.summary = "oxide"; spec.authors = ["a"]; spec.extensions = ["ext/oxide/extconf.rb"] }
    RUBY
    gem = Fledge::GitGem.new(name: "oxide", version: "1.0.0", uri: "https://example.com/oxide.git", revision: "a" * 40,
      glob: "gems/*/*.gemspec", ref: nil, submodules: false)
    root = Fledge::MobileExtensions::Sources.unpack(Fledge::GitPackage.new(gem, checkout), File.join(@dir, "work", "ios-arm64", "oxide-1.0.0"))

    assert_equal File.join(@dir, "work", "ios-arm64", "oxide-1.0.0", "gems", "oxide"), root
    assert_equal "# extconf\n", File.read(File.join(root, "ext", "oxide", "extconf.rb"))
  end

  # A desktop's RubyGems copies an extconf.rb's extension into the gem's
  # first require path, where Bundler's templates from 2.2.0 to 4.0.0
  # have the gem's own Ruby require_relative it. A phone links it in,
  # so the stub stands at that path and asks for the linked extension.
  def test_a_stub_stands_where_a_desktop_has_the_extensions_file
    _, package = native_gem(name: "adder", extensions: ["ext/adder/extconf.rb"],
      files: { "lib/adder.rb" => "require_relative \"adder/adder\"\n", "ext/adder/extconf.rb" => "create_makefile(\"adder/adder\")\n" })
    root = unpacked(package)

    stub = Fledge::MobileExtensions::Stub.for(package, "adder/adder", root:, gem_dir: "lib/ruby/gems/4.1.0+5", phone: ios)

    assert_equal "lib/ruby/gems/4.1.0+5/gems/adder-1.0.0/lib/adder/adder.rb", stub.path
    assert_equal :file, stub.type
    assert_equal Fledge::MobileExtensions::Stub.source("adder/adder", ios), stub.content
  end

  # Where the gem's Ruby file has the extension's name, as bigdecimal's
  # lib/bigdecimal.rb has bigdecimal.so's, a require of the path finds
  # that file on a desktop too, and the gem's own file stays.
  def test_no_stub_replaces_a_ruby_file_of_the_extensions_name
    _, package = native_gem(files: { "lib/native.rb" => "require \"native.so\"\n", "ext/native/extconf.rb" => "create_makefile(\"native\")\n" })

    assert_nil Fledge::MobileExtensions::Stub.for(package, "native", root: unpacked(package), gem_dir: "lib/ruby/gems/4.1.0+5", phone: ios)
  end

  # RubyGems copies into the first of the gemspec's require paths
  # (Gem::Ext::Builder#build_extension's lib_dir), and a path gem is in
  # the app's folder, where Bundler loads it from.
  def test_a_path_gems_stub_is_in_its_first_require_path_in_the_app
    folder = File.join(@dir, "gems", "twice")
    FileUtils.mkdir_p(File.join(folder, "src"))
    File.write(File.join(folder, "twice.gemspec"), <<~RUBY)
      Gem::Specification.new do |spec|
        spec.name = "twice"
        spec.version = "1.0.0"
        spec.authors = ["Fledge"]
        spec.summary = "A gem with two require paths"
        spec.files = ["src/twice.rb", "ext/twice/extconf.rb"]
        spec.require_paths = ["src", "lib"]
        spec.extensions = ["ext/twice/extconf.rb"]
      end
    RUBY
    gem = Fledge::PathGem.new(name: "twice", version: "1.0.0", folder:, app_path: "gems/twice", glob: "{,*,*/*}.gemspec", inside: true)

    stub = Fledge::MobileExtensions::Stub.for(Fledge::PathPackage.new(gem), "twice/twice", root: folder, gem_dir: "lib/ruby/gems/4.1.0+5", phone: ios)

    assert_equal "app/gems/twice/src/twice/twice.rb", stub.path
    FileUtils.mkdir_p(File.join(folder, "lib", "twice"))
    File.write(File.join(folder, "lib", "twice", "twice.rb"), "")
    assert_nil Fledge::MobileExtensions::Stub.for(Fledge::PathPackage.new(gem), "twice/twice", root: folder, gem_dir: "lib/ruby/gems/4.1.0+5", phone: ios),
      "a stub in src would hide lib's file from require \"twice/twice\""
  end

  # An extension loaded from a file on Android is where a desktop's
  # RubyGems leaves it: copied into the gem's first require path, which
  # Ruby finds first, and in the gem's extension folder for the target's
  # platform, which RubyGems puts on $LOAD_PATH after it
  # (Gem::Ext::ExtConfBuilder.build; Gem::BasicSpecification#full_require_paths).
  def test_a_gems_extension_file_is_in_its_require_path_and_its_extension_folder
    _, package = native_gem(name: "adder", extensions: ["ext/adder/extconf.rb"])

    links = Fledge::MobileExtensions::Library.links(package, "adder/adder", platform: "x86_64-linux-android", gem_dir: "lib/ruby/gems/4.1.0+5",
      api: "4.1.0+5")

    assert_equal [
      "lib/ruby/gems/4.1.0+5/gems/adder-1.0.0/lib/adder/adder.so",
      "lib/ruby/gems/4.1.0+5/extensions/x86_64-linux-android/4.1.0+5/adder-1.0.0/adder/adder.so",
], links
  end

  # A library for Ruby's ffi that an extconf.rb builds for iOS, as
  # sassc's builds libsass, has the file name of iOS's Ruby, whose DLEXT
  # is a Mac's, where a desktop's RubyGems leaves it.
  def test_an_ios_library_an_extconf_builds_is_where_rubygems_leaves_a_bundle
    _, package = native_gem(name: "sassy", extensions: ["ext/extconf.rb"])

    links = Fledge::MobileExtensions::Library.links(package, "sassy/libsass", platform: "arm64-darwin", gem_dir: "lib/ruby/gems/4.1.0+5",
      api: "4.1.0+5-static", ext: "bundle")

    assert_equal [
      "lib/ruby/gems/4.1.0+5/gems/sassy-1.0.0/lib/sassy/libsass.bundle",
      "lib/ruby/gems/4.1.0+5/extensions/arm64-darwin/4.1.0+5-static/sassy-1.0.0/sassy/libsass.bundle",
    ], links
  end

  # Bundler keeps a git gem's extensions under bundler/gems/extensions,
  # named for the checkout; a path gem has no extension folder.
  def test_a_git_or_path_gems_extension_file_is_where_bundler_leaves_it
    gem = Fledge::GitGem.new(name: "oxide", version: "1.0.0", uri: "https://example.com/oxide.git", revision: "a" * 40,
      glob: "{,*,*/*}.gemspec", ref: nil, submodules: false)
    File.write(File.join(@dir, "oxide.gemspec"), <<~RUBY)
      Gem::Specification.new { |spec| spec.name = "oxide"; spec.version = "1.0.0"; spec.summary = "o"; spec.authors = ["a"] }
    RUBY
    git = Fledge::GitPackage.new(gem, @dir)
    folder = File.join(@dir, "gems", "twice")
    FileUtils.mkdir_p(folder)
    File.write(File.join(folder, "twice.gemspec"), <<~RUBY)
      Gem::Specification.new { |spec| spec.name = "twice"; spec.version = "1.0.0"; spec.summary = "t"; spec.authors = ["a"]; spec.require_paths = ["src", "lib"] }
    RUBY
    path = Fledge::PathPackage.new(Fledge::PathGem.new(name: "twice", version: "1.0.0", folder:, app_path: "gems/twice", glob: "{,*,*/*}.gemspec",
      inside: true))

    assert_equal [
      "lib/ruby/gems/4.1.0+5/bundler/gems/#{git.scope}/lib/oxide/oxide.so",
      "lib/ruby/gems/4.1.0+5/bundler/gems/extensions/aarch64-linux-android/4.1.0+5-static/#{git.scope}/oxide/oxide.so",
],
      Fledge::MobileExtensions::Library.links(git, "oxide/oxide", platform: "aarch64-linux-android", gem_dir: "lib/ruby/gems/4.1.0+5",
        api: "4.1.0+5-static")
    assert_equal ["app/gems/twice/src/twice/twice.so"],
      Fledge::MobileExtensions::Library.links(path, "twice/twice", platform: "aarch64-linux-android", gem_dir: "lib/ruby/gems/4.1.0+5",
        api: "4.1.0+5")
  end

  # The stub asks for the feature by its .so name, which Ruby looks up
  # among the linked extensions however the phone names its own
  # (DLEXT is bundle on iOS) and which no .rb answers, so it cannot
  # require itself; a feature with a quote stays one Ruby string.
  def test_the_stub_requires_the_linked_feature_by_its_so_name
    assert_equal "require \"adder/adder.so\"\n", Fledge::MobileExtensions::Stub.source("adder/adder", ios).lines.last
    assert_equal "require \"a\\\"b.so\"\n", Fledge::MobileExtensions::Stub.source("a\"b", ios).lines.last
    assert_valid_ruby Fledge::MobileExtensions::Stub.source("a\"b", ios)
  end

  def assert_valid_ruby(source)
    assert RubyVM::InstructionSequence.compile(source), source
  end

  # The files of +package+'s .gem, unpacked as Fledge::MobileExtensions
  # unpacks them to compile.
  def unpacked(package)
    root = File.join(@dir, "unpacked", package.spec.full_name)
    Gem::Package.new(package.path).extract_files(root)
    root
  end

  def test_a_gem_without_extensions_asks_for_no_compiler
    gem, package = native_gem(extensions: [], files: { "lib/pure.rb" => "" })

    assert_empty Fledge::MobileExtensions.problems(gem, package, ios, Fledge::Platform.find("arm64-darwin"))
  end

  # The Ruby that runs a gem's build is this computer's, which must load
  # its own extensions: an iOS Ruby keeps its own at the paths a Mac's
  # has, in a folder of the same name (arm64-darwin), and dlopen refuses
  # one built for iOS. So the load path gets the phone's rbconfig.rb
  # alone, loaded at its own path, from which it finds its folders.
  def phone_arch_dir
    arch_dir = File.join(@dir, "phone", "lib", "ruby", "4.1.0", "arm64-darwin")
    FileUtils.mkdir_p(File.join(arch_dir, "json", "ext"))
    File.write(File.join(arch_dir, "rbconfig.rb"), "module RbConfig; end\n")
    File.write(File.join(arch_dir, "json", "ext", "parser.bundle"), "phone")
    arch_dir
  end

  def assert_phone_rbconfig_alone(folder, arch_dir)
    refute_equal arch_dir, folder
    assert_equal ["rbconfig.rb"], Dir.children(folder)
    assert_equal "load #{File.join(arch_dir, 'rbconfig.rb').dump}\n", File.read(File.join(folder, "rbconfig.rb"))
  end

  def test_an_extconf_runs_with_the_phones_rbconfig_but_not_its_extensions
    arch_dir = phone_arch_dir
    target = Fledge::MobileExtensions::Target.new(name: "ios-arm64", root: @dir, arch_dir:, libdir: @dir, environment: {}, abi: nil)
    ran = nil
    build = Fledge::MobileExtensions::ExtconfBuild.new(ruby: "ruby", work: File.join(@dir, "work"), load_path: ["/gems/lib"],
      environment: {}, run: -> (_env, *command, **) { ran = command and raise StopIteration })
    FileUtils.mkdir_p([folder = File.join(@dir, "ext"), File.join(@dir, "work")])
    assert_raises(StopIteration) { build.call(target, "native 1.0.0", folder, "extconf.rb", [], 0, rust: false) }

    includes = ran.each_cons(2).select { |flag, _| flag == "-I" }.map(&:last)
    assert_equal "/gems/lib", includes.last
    assert_phone_rbconfig_alone(includes.first, arch_dir)
  end

  def test_a_rakefile_runs_with_the_phones_rbconfig_but_not_its_extensions
    arch_dir = phone_arch_dir
    target = Fledge::MobileExtensions::Target.new(name: "x86_64-linux-android", root: @dir, arch_dir:, libdir: @dir, environment: {}, abi: "x86_64")
    env = nil
    rake = Fledge::MobileExtensions::RakeBuild.new(ruby: "ruby", work: File.join(@dir, "work"), environment: {},
      run: -> (given, *, **) { env = given and raise StopIteration }, load_path: ["/gems/lib"], built_for: Fledge::MobileExtensions::BuiltFor.new(ndk: nil))
    FileUtils.mkdir_p(root = File.join(@dir, "held"))
    assert_raises(StopIteration) { rake.call(target, "held 1.0.0", Gem::Specification.new("held", "1.0.0"), root, "Rakefile", [], 0) }

    includes = env.fetch("RUBYOPT").split.grep(/\A-I/).map { |flag| flag.delete_prefix("-I") }
    assert_equal "/gems/lib", includes.last
    assert_phone_rbconfig_alone(includes.first, arch_dir)
  end
end
