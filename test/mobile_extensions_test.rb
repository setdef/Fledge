# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/stand_in_android"
require_relative "support/stand_in_program"
require "stringio"
require_relative "support/gems"
require "fledge/native_build"

# Native gems on phones: which extensions Fledge compiles, how the
# link flags are written, and where an Android NDK is found. test/integration/mobile_extensions_build_test.rb
# compiles a real gem for every target of a phone, with the real mobile
# runtimes and tools where this computer has them.
class MobileExtensionsTest < Minitest::Test
  include StandInAndroid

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
  # extconf.rb's create_makefile runs both and mkmf's: the extension is
  # the shared object a desktop's makes, with its Init function's own
  # name, and the report says where it ran. This computer's Ruby and
  # rbconfig.rb stand in for a phone's: nothing here compiles.
  def test_the_shim_runs_mkmfs_create_makefile_for_a_shared_object_and_reports_where_it_ran
    shim = File.join(@dir, "shim.rb")
    File.write(shim, Fledge::MobileExtensions::SHIM)
    File.write(File.join(@dir, "probe.c"), "void Init_probe(void) {}\n")
    File.write(File.join(@dir, "extconf.rb"), "require \"mkmf\"\ncreate_makefile(\"probe/probe\")\n")
    env = { "RUBYOPT" => nil, "RUBYLIB" => nil, "FLEDGE_REPORT" => File.join(@dir, "report.json"), "FLEDGE_LIBRUBYARG" => "-lruby", "FLEDGE_DLDFLAGS" => "-Wl,-z,now" }

    output, status = Open3.capture2e(env, RbConfig.ruby, "--disable-gems", "-r", shim, "extconf.rb", chdir: @dir)

    assert status.success?, output
    assert_equal ["probe/probe"], JSON.parse(File.read(File.join(@dir, "report.json"))).map { |report| report.fetch("feature") }
    makefile = File.read(File.join(@dir, "Makefile"))
    refute_includes makefile, "-DInit_probe="
    assert_includes makefile, "-Wl,-z,now"
  end

  def write_shim(shim)
    path = File.join(@dir, "shim.rb")
    File.write(path, shim)
    path
  end

  # Runs +extconf+ in @dir with +shim+ on this computer's Ruby, which reads
  # an rbconfig.rb of its own with the arch of a phone, and first loads
  # +computer+, what stands in for another computer.
  def shimmed(shim, extconf, env = {}, computer: nil)
    path = write_shim(shim)
    File.write(File.join(@dir, "extconf.rb"), extconf)
    phone = FileUtils.mkdir_p(File.join(@dir, "phone")).first
    File.write(File.join(phone, "rbconfig.rb"),
      "load #{RbConfig.method(:ruby).source_location.first.dump}\nRbConfig::CONFIG[\"arch\"] = \"aarch64-linux-android\"\n")
    first = ["-I", phone]
    if computer
      File.write(File.join(@dir, "computer.rb"), "Object.send(:remove_const, :RUBY_PLATFORM)\nRUBY_PLATFORM = #{computer.dump}\n")
      first += ["-r", File.join(@dir, "computer.rb")]
    end
    base = { **ENV.keys.grep(Fledge::NativeBuild::SCRUBBED).to_h { |name| [name, nil] }, "FLEDGE_REPORT" => File.join(@dir, "report.json"), "FLEDGE_LIBRUBYARG" => "-lruby" }
    output, status = Open3.capture2e(base.merge(env), RbConfig.ruby, "--disable-gems", *first, "-r", path, "extconf.rb", chdir: @dir)
    assert status.success?, output
    output
  end

  # What a gem reads of the platform while it compiles for a phone, and
  # that CROSS_COMPILING || RUBY_PLATFORM is the computer's.
  def test_an_extconf_rb_reads_the_phones_platform_and_cross_compiling_the_computers
    shimmed(Fledge::MobileExtensions::SHIM, "File.write(\"said\", [RbConfig::CONFIG[\"arch\"], RUBY_PLATFORM, Ruby::PLATFORM, CROSS_COMPILING, " \
      "RUBY_DESCRIPTION, File::ALT_SEPARATOR.inspect].join(\"\\n\"))\ncreate_makefile(\"probe\")\n")

    assert_equal [*["aarch64-linux-android"] * 3, RUBY_PLATFORM, RUBY_DESCRIPTION, File::ALT_SEPARATOR.inspect],
      File.readlines(File.join(@dir, "said"), chomp: true)
  end

  # A Windows computer's Ruby is mingw's, whose mkmf would have every object
  # depend on a win32.h, which a phone's headers lack.
  def test_the_makefile_of_a_mingw_computer_depends_on_no_header_of_windows
    File.write(File.join(@dir, "probe.c"), "void Init_probe(void) {}\n")
    File.write(File.join(@dir, "depend"), "probe.o: probe.c\n")

    shimmed(Fledge::MobileExtensions::SHIM, "create_header\ncreate_makefile(\"probe\")\n", computer: "x64-mingw-ucrt")

    refute_includes File.read(File.join(@dir, "Makefile")), "win32.h"
  end

  # A library's configure starts by its path, which Windows can't do.
  def test_a_windows_computer_starts_a_script_by_its_path
    File.binwrite(File.join(@dir, "configure"), "#!/bin/sh\necho ran > said\n")

    shimmed(Fledge::MobileExtensions::TOOLS, "system('./configure') or abort('configure did not start')\n", computer: "x64-mingw-ucrt")

    assert_equal "ran\n", File.read(File.join(@dir, "said"))
  end

  # mkmf's checks link a program, which Windows runs only when its name
  # ends in .exe, and so the linker's output has that name there.
  def test_a_windows_computer_names_the_programs_mkmfs_checks_link_with_exe
    File.write(File.join(@dir, "probe.c"), "void Init_probe(void) {}\n")
    extconf = "File.write(\"said\", [$EXEEXT, RbConfig::CONFIG[\"EXEEXT\"]].join(\" \"))\ncreate_makefile(\"probe\")\n"

    said = shimmed(Fledge::MobileExtensions::SHIM, extconf, { "FLEDGE_EXEEXT" => ".exe" })

    assert_equal ".exe .exe", File.read(File.join(@dir, "said")), said
  end

  def test_a_build_that_starts_ruby_again_names_this_computers_ruby_with_its_exe
    shimmed(Fledge::MobileExtensions::TOOLS, "File.write(\"said\", RbConfig.ruby)\n",
      { "FLEDGE_EXEEXT" => ".exe", "FLEDGE_RUBY" => "/host/ruby/bin/ruby.exe" })

    assert_equal "/host/ruby/bin/ruby.exe", File.read(File.join(@dir, "said"))
  end

  # rbconfig.rb records the compiler of the computer that built the
  # runtime, in the preprocessor's command too, and no computer of a
  # developer's has it. The compiler here is Ruby, and prints the source it is
  # given last, as a preprocessor would.
  def test_mkmf_preprocesses_with_the_phones_compiler
    compiler = File.join(@dir, "compiler.rb")
    File.write(compiler, "puts \"-E\" if ARGV.include?(\"-E\")\nputs File.read(ARGV.last)\n")

    shimmed(Fledge::MobileExtensions::SHIM, "File.write(\"said\", [egrep_cpp(/^-E$/, \"\"), egrep_cpp(/^yes$/, \"yes\\n\")].inspect)\ncreate_makefile(\"probe\")\n",
      { "FLEDGE_CC" => "#{RbConfig.ruby} #{compiler}" })

    assert_equal "[true, true]", File.read(File.join(@dir, "said"))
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
  # any other: Cargo builds a shared library (MobileExtensions::Rust).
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
  # computer keeps this computer's compilers. On Windows, whose NDK keeps
  # libclang beside clang.exe, a compiler is clang told its target.
  def test_rust_for_an_android_abi_takes_the_ndks_compilers_for_that_target_alone
    { "x86_64-linux" => ["lib", ""], "x64-mingw-ucrt" => ["bin", ".exe"] }.each do |host, (libclang, exe)|
      ndk = Fledge::MobileExtensions::NDK.new("/ndk", host: Fledge::Platform.find(host))
      compiler = "x86_64-linux-android34-clang"

      environment = Fledge::MobileExtensions::Rust.android("x86_64-linux-android", ndk:, compiler:, resource: "/r")

      toolchain = File.dirname(ndk.bin)
      assert_equal({
        "CARGO_BUILD_TARGET" => "x86_64-linux-android",
        "CC_x86_64_linux_android" => ndk.compiler(compiler),
        "CXX_x86_64_linux_android" => ndk.compiler("#{compiler}++"),
        "AR_x86_64_linux_android" => "#{ndk.bin}/llvm-ar#{exe}",
        "LIBCLANG_PATH" => "#{toolchain}/#{libclang}",
        "BINDGEN_EXTRA_CLANG_ARGS_x86_64_linux_android" =>
          "--target=x86_64-linux-android34 --sysroot=#{toolchain}/sysroot -resource-dir /r",
      }, environment, host)
    end
  end

  # clang on Windows names its resource folder with backslashes, which
  # bindgen's arguments would read as escapes.
  def test_the_resource_folder_of_windows_clang_is_named_with_forward_slashes
    ndk = stand_in_ndk("x64-mingw-ucrt")
    StandInProgram.write(ndk.tool("clang"), "puts 'C:\\ndk\\clang\\21'\n")

    assert_equal "C:/ndk/clang/21", ndk.resource_dir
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

  def test_x64_windows_compiles_for_android_what_a_mac_or_linux_does
    [{ extensions: ["ext/native/extconf.rb"] }, { extensions: ["ext/native/Rakefile"] }, { dependencies: { "rb_sys" => ">= 0" } }].each do |shape|
      gem, package = native_gem(**shape)

      assert_empty Fledge::MobileExtensions.problems(gem, package, android, Fledge::Platform.find("x64-mingw-ucrt")), shape
    end
  end

  def test_an_ios_extension_is_compiled_on_a_mac_alone
    gem, package = native_gem

    %w[x86_64-linux x64-mingw-ucrt].each do |name|
      problems = Fledge::MobileExtensions.problems(gem, package, ios, Fledge::Platform.find(name))

      assert_equal [
"native 1.0.0 has an extension to compile for ios, which takes Xcode's compilers. Run fledge ios vendor on a Mac, and bring its " \
  "vendor/fledge folder here, with a commit or a copy, then write the project again. Or write the project on a Mac. " \
  "Leave it out of the app's ios build (gem \"native\", platforms: [...] in the Gemfile) to do without it.",
], problems, name
    end
  end

  # Google publishes no NDK that runs as ARM64 Windows' own.
  def test_arm64_windows_compiles_no_extension_for_android
    gem, package = native_gem

    problems = Fledge::MobileExtensions.problems(gem, package, android, Fledge::Platform.find("aarch64-mingw-ucrt"))

    assert_includes problems.first, "native 1.0.0 has an extension to compile for android"
    assert_includes problems.first, "x64 Windows, a Mac, or Linux"
  end

  def test_the_toolchain_file_of_each_phone_names_the_command_that_wrote_it
    assert_includes Fledge::MobileExtensions::CMake.ios(triple: "arm64-apple-ios15.0", sysroot: "/s", cc: "cc", cxx: "c++"),
      "# Written by fledge ios project for one target"
    assert_includes Fledge::MobileExtensions::CMake.android(ndk: "/ndk", abi: "x86_64", compiler: "x86_64-linux-android34-clang"),
      "# Written by fledge android project for one target"
  end

  def test_the_compiler_wrapper_for_iOS_names_the_command_that_wrote_it
    assert_includes Fledge::MobileExtensions::RakeBuild::DYLIB, "# Written by fledge ios project: runs the compiler"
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
  # libSDL3.so, goes into the package beside the extensions; the NDK's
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

  # clang gives its target as it was told it, so a slice's is a Mac's, which
  # configure scripts know, and an option says which system it compiles for.
  def test_an_ios_slice_is_aimed_at_under_the_name_of_a_macs_target
    flags = %w[arm64-apple-ios15.0 arm64-apple-ios16.4-simulator].map { |triple| Fledge::MobileExtensions::IOSTriple.parse(triple).clang_flags }

    assert_equal [%w[-target arm64-apple-darwin -miphoneos-version-min=15.0], %w[-target arm64-apple-darwin -mios-simulator-version-min=16.4]], flags
  end

  # For an Android ABI, the NDK's own toolchain file, given the ABI and
  # the API level the runtime was built for, as Gradle gives it.
  def test_an_android_toolchain_file_takes_the_ndks_with_the_abi_and_api_level
    text = Fledge::MobileExtensions::CMake.android(ndk: "/sdk/ndk/30", abi: "x86_64", compiler: "x86_64-linux-android34-clang")

    assert_includes text, "set(ANDROID_ABI x86_64)"
    assert_includes text, "set(ANDROID_PLATFORM android-34)"
    assert_includes text, 'include("/sdk/ndk/30/build/cmake/android.toolchain.cmake")'
  end

  # The shared C++ runtime, which every other C++ library of the app
  # links, unless the gem's own build names another, and before the
  # NDK's file, which would otherwise choose the static one.
  def test_an_android_toolchain_file_takes_the_shared_cpp_runtime_unless_the_build_names_one
    text = Fledge::MobileExtensions::CMake.android(ndk: "/sdk/ndk/30", abi: "x86_64", compiler: "x86_64-linux-android34-clang")

    assert_includes text, "if(NOT DEFINED ANDROID_STL)\n  set(ANDROID_STL c++_shared)\nendif()\n"
    assert_operator text.index("ANDROID_STL"), :<, text.index("include(")
  end

  # A toolchain file says what wrote it and why CMake reads it, and
  # cites no record of Fledge's own, which its reader does not have.
  def test_a_toolchain_file_says_what_wrote_it_and_cites_no_record
    files = [
      Fledge::MobileExtensions::CMake.ios(triple: "arm64-apple-ios15.0", sysroot: "/s", cc: "cc", cxx: "c++"),
      Fledge::MobileExtensions::CMake.android(ndk: "/sdk/ndk/30", abi: "x86_64", compiler: "x86_64-linux-android34-clang"),
    ]

    files.each do |text|
      assert_match(/\A# Written by fledge (?:ios|android) project for one target of a phone/, text)
      refute_match(/ADR/, text)
    end
  end

  def test_a_path_in_a_toolchain_file_stays_one_cmake_string
    text = Fledge::MobileExtensions::CMake.android(ndk: '/my "ndk" $HOME\\x', abi: "x86_64", compiler: "x86_64-linux-android34-clang")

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
      Fledge::MobileExtensions::NDK.find(places(sdks: [sdk]), host: Fledge::Platform.find("x86_64-linux")).root
    assert_equal explicit, Fledge::MobileExtensions::NDK.find(places(folder: explicit, variable: "ANDROID_NDK_ROOT", sdks: [sdk]), host: Fledge::Platform.find("x86_64-linux")).root
    assert_equal File.join(explicit, "toolchains", "llvm", "prebuilt", "linux-x86_64", "bin"),
      Fledge::MobileExtensions::NDK.new(explicit, host: Fledge::Platform.find("x86_64-linux")).bin
  end

  def places(**) = Fledge::MobileExtensions::NDK::Places.new(**)

  def test_a_missing_ndk_says_what_to_install_and_where_it_looked
    error = assert_raises(Fledge::Error) { Fledge::MobileExtensions::NDK.find(places(home: @dir), host: Fledge::Platform.find("x86_64-linux")) }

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

  # The files of +package+'s .gem, unpacked as Fledge::MobileExtensions
  # unpacks them to compile.
  def unpacked(package)
    root = File.join(@dir, "unpacked", package.spec.full_name)
    Gem::Package.new(package.path).extract_files(root)
    root
  end

  # The runtimes the build takes this computer's runtime from: one
  # archive, as Fledge::Runtimes finds it.
  StandInRuntimes = Data.define(:file) do
    def archive(_platform) = file
  end

  # A phone Ruby's root for iOS, whose slices' rbconfig.rb records the
  # compiler, and so the target, each was built with.
  def ios_tree
    tree = File.join(@dir, "phone")
    { "ios-arm64" => "arm64-apple-ios15.0", "ios-arm64-simulator" => "arm64-apple-ios15.0-simulator" }.each do |slice, triple|
      Fledge::Entry.file("OutfittedRuby.xcframework/#{slice}/lib/ruby/4.1.0/arm64-darwin/rbconfig.rb",
        "module RbConfig\n  CONFIG = {}\n  CONFIG[\"CC\"] = \"clang -target #{triple}\"\nend\n").write_into(tree)
    end
    tree
  end

  # A build of +gem+'s +package+ for iOS on this computer, as +host+,
  # whose runtime's Ruby is a stand-in that writes down what it was asked
  # to run in +asked+ and fails, as an extconf.rb that can't configure
  # fails. Xcode's xcrun is a stand-in too, which names an SDK and a
  # compiler. Yields the build and its log.
  def ios_build(gem, package, host, asked)
    top = File.join(@dir, "runtime", "fledge-runtime-#{host}")
    StandInProgram.write(File.join(top, "bin", "ruby"), "File.write(#{asked.dump}, ARGV.join(\"\\n\"))\nexit 1\n")
    runtimes = StandInRuntimes.new(Fledge::Archive.pack(top, to: File.join(@dir, "runtime.tar.gz")))
    tools = File.join(@dir, "tools")
    StandInProgram.write(File.join(tools, Gem.win_platform? ? "xcrun.exe" : "xcrun"),
      "puts(ARGV.include?(\"--show-sdk-path\") ? \"/Xcode/iPhoneOS.sdk\" : \"/Xcode/bin/\#{ARGV.last}\")\n")
    kept = ENV.fetch("PATH")
    ENV["PATH"] = [tools, kept].join(File::PATH_SEPARATOR)
    log = StringIO.new
    yield Fledge::MobileExtensions.new(platform: ios, packages: { gem => package }, build_args: {}, host:, runtimes:,
      work: File.join(@dir, "work"), log:, gem_dir: "lib/ruby/gems/4.1.0+5", names: names(host)), log
  ensure
    ENV["PATH"] = kept if kept
  end

  # A gem's extension runs, through mkmf's shim, on the Ruby of this
  # computer's runtime, unpacked into the build's folder.
  def test_a_gems_extension_runs_on_the_ruby_of_this_computers_runtime
    gem, package = native_gem
    asked = File.join(@dir, "asked.txt")
    ios_build(gem, package, Fledge::Platform.find("arm64-darwin"), asked) do |build, log|
      error = assert_raises(Fledge::Error) { build.call(ios_tree) }

      assert_equal "compiling native 1.0.0's extension extconf.rb for ios-arm64 failed; the tools' output is above", error.message
      assert_equal ["native"], error.gems
      assert_equal "Compiling native 1.0.0's extension extconf.rb for ios-arm64\n", log.string
      assert_equal ["--disable-gems", "extconf.rb"], File.readlines(asked, chomp: true).values_at(0, -1)
    end
  end

  def test_a_windows_computer_compiles_no_extension_for_a_phone
    gem, package = native_gem
    asked = File.join(@dir, "asked.txt")
    ios_build(gem, package, Fledge::Platform.find("x64-mingw-ucrt"), asked) do |build, _|
      error = assert_raises(Fledge::Error) { build.call(ios_tree) }

      assert_equal "Fledge compiles no extension for ios on Windows", error.message
      refute_path_exists asked
    end
  end

  def test_an_android_build_on_windows_runs_the_runtimes_ruby_from_its_folder_on_windows
    gem, package = native_gem
    asked = File.join(@dir, "asked.txt")
    top = File.join(@dir, "windows-runtime", "fledge-runtime-x64-mingw-ucrt")
    StandInProgram.write(File.join(top, "ruby", "bin", "ruby.exe"), "File.write(#{asked.dump}, ARGV.join(\"\\n\"))\nexit 1\n")
    host = Fledge::Platform.find("x64-mingw-ucrt")
    android_build(gem, package, host, host_tree: top) do |build|
      assert_raises(Fledge::Error) { build.call(stand_in_android_runtime) }

      assert_equal ["--disable-gems", "extconf.rb"], File.readlines(asked, chomp: true).values_at(0, -1)
    end
  end

  # A build that can give no name without a space to a folder it has to
  # build in or with refuses before anything runs.
  def test_an_android_build_that_can_give_no_name_without_a_space_runs_nothing
    gem, package = native_gem
    asked = File.join(@dir, "asked.txt")
    top = File.join(@dir, "host-runtime", "fledge-runtime-x86_64-linux")
    StandInProgram.write(File.join(top, "bin", "ruby"), "File.write(#{asked.dump}, \"ran\")\n")
    host = Fledge::Platform.find("x86_64-linux")
    @work = File.join(@dir, "My Apps", "work")
    FileUtils.mkdir_p(File.dirname(@work))
    names = Fledge::MobileExtensions::SpacelessNames.new(host:, roots: [File.dirname(@work)])

    android_build(gem, package, host, host_tree: top, names:) do |build, log|
      error = assert_raises(Fledge::Error) { build.call(stand_in_android_runtime) }

      assert_includes error.message, "Move #{@work} to a folder with no space in its path"
      assert_empty log.string
      refute_path_exists asked
    end
  end

  def android_build(gem, package, host, host_tree:, names: names(host))
    log = StringIO.new
    ndk = stand_in_ndk(host.name)
    places = Fledge::MobileExtensions::NDK::Places.new(folder: ndk.root, variable: "ANDROID_NDK_ROOT")
    yield Fledge::MobileExtensions.new(platform: android, packages: { gem => package }, build_args: {}, host:, runtimes: nil,
      work: @work, log:, gem_dir: "lib/ruby/gems/4.1.0+5", ndk_places: places, host_tree:, names:), log
  end

  # The names of a build whose folders, the tests' own, have no space.
  def names(host)
    Fledge::MobileExtensions::SpacelessNames.new(host:)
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
    assert_raises(StopIteration) { build.call(target, "native 1.0.0", folder, "extconf.rb", [], rust: false) }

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
    assert_raises(StopIteration) { rake.call(target, "held 1.0.0", Gem::Specification.new("held", "1.0.0"), root, "Rakefile", []) }

    includes = env.fetch("RUBYOPT").split.grep(/\A-I/).map { |flag| flag.delete_prefix("-I") }
    assert_equal "/gems/lib", includes.last
    assert_phone_rbconfig_alone(includes.first, arch_dir)
  end

  # A folder of the SDK's ndk/ is read by the version its name starts with.
  def test_the_newest_ndk_is_the_one_whose_folders_name_starts_with_the_highest_version
    sdk = File.join(@dir, "sdk")
    %w[9.0.1 27.3.13750724 30.0.14904198 side-by-99.0].each do |version|
      FileUtils.mkdir_p(File.join(sdk, "ndk", version, "toolchains", "llvm", "prebuilt", "linux-x86_64", "bin"))
    end

    found = Fledge::MobileExtensions::NDK.find(places(sdks: [sdk], home: @dir), host: Fledge::Platform.find("x86_64-linux"))

    assert_equal File.join(sdk, "ndk", "30.0.14904198"), found.root
  end

  def test_a_missing_ndk_lists_each_sdk_it_looked_in_once
    host = Fledge::Platform.find("x86_64-linux")
    defaults = [File.join(@dir, "Library", "Android", "sdk", "ndk"), File.join(@dir, "Android", "Sdk", "ndk")].join(", ")
    {
      places(home: @dir) => defaults,
      places(home: @dir, sdks: ["", "/a", "/a"]) => "/a/ndk, #{defaults}",
    }.each do |places, looked|
      error = assert_raises(Fledge::Error) { Fledge::MobileExtensions::NDK.find(places, host:) }

      assert error.message.end_with?("It looked in ANDROID_NDK_ROOT, ANDROID_NDK_HOME and in #{looked}."), error.message
    end
  end

  def test_places_name_no_ndk_unless_given_one
    assert_equal [nil, nil, []], places.to_h.values_at(:folder, :variable, :sdks)
  end

  def test_a_named_folder_with_no_toolchain_is_refused_by_what_named_it
    host = Fledge::Platform.find("x86_64-linux")
    named = places(folder: @dir, variable: "ANDROID_NDK_ROOT")

    error = assert_raises(Fledge::Error) { Fledge::MobileExtensions::NDK.find(named, host:) }

    assert_equal "ANDROID_NDK_ROOT names #{@dir}, which has no NDK toolchain for x86_64-linux: " \
      "#{File.join(@dir, 'toolchains', 'llvm', 'prebuilt', 'linux-x86_64', 'bin')} is missing.", error.message
  end

  def test_a_gem_without_extensions_is_compiled_into_nothing
    gem, package = native_gem(extensions: [], files: { "lib/pure.rb" => "" })
    top = File.join(@dir, "runtime", "fledge-runtime-arm64-darwin")
    FileUtils.mkdir_p(top)
    ios_build(gem, package, Fledge::Platform.find("arm64-darwin"), File.join(@dir, "asked.txt")) do |build, log|
      built = build.call(ios_tree)

      assert_equal [[], []], built.targets.values.map(&:libraries)
      assert_empty log.string
    end
  end
end
