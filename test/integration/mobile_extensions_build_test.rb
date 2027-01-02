# frozen_string_literal: true

require_relative "../test_helper"
require "json"
require "open3"
require "stringio"
require_relative "../support/android"
require_relative "../support/ios"
require_relative "../support/phone_builds"
require_relative "../support/unpacked_runtimes"

# Native gems on phones, compiled for real: a gem's extension for
# every target of a phone, with the real mobile runtimes and tools
# where this computer has them. test/mobile_extensions_test.rb covers
# which extensions Fledge compiles and how it writes what links them.
# test/integration/mobile_extensions_project_test.rb writes whole
# projects, in a process of its own.
#
# The Android tests skip without the Android runtime, the NDK, CMake, or
# Rust's Android targets, and fail instead where FLEDGE_REQUIRE_ANDROID
# is set, as in CI's x86_64 Linux leg, which has them
# all (AndroidRequired). The iOS tests skip off a Mac, or without the
# iOS runtime, CMake, or Rust's iOS targets, and fail instead where
# FLEDGE_REQUIRE_IOS is set, as in CI's macOS leg's iOS integration tests
# step, which has them all (IOSRequired).
class MobileExtensionsBuildTest < Minitest::Test
  include AndroidRequired
  include IOSRequired
  include PhoneBuilds

  # The real tools: Xcode and a built iOS runtime, as rake runtime writes
  # it, and the desktop runtime of this Mac, whose Ruby runs mkmf.
  # Without the iOS runtime they skip even where FLEDGE_REQUIRE_RUNTIME
  # is set, since that asks for this computer's own runtime, the one CI's
  # legs download. The macOS leg selects the Xcode runtime/sources.yml pins
  # and installs XcodeGen for its iOS integration tests, which have the
  # iOS runtime too, and run these tests with FLEDGE_REQUIRE_IOS set.
  def test_a_c_extension_is_compiled_for_the_device_and_the_simulator
    runtimes = real_runtimes("ios")
    greeter = File.expand_path("../../test/fixtures/native_phone/gems/adder", __dir__)
    spec_package = Fledge::PathPackage.new(path_gem(greeter))
    built = compile(runtimes, ios, { path_gem(greeter) => spec_package })

    assert_equal %w[ios-arm64 ios-arm64-simulator], built.targets.keys
    platforms = built.targets.transform_values do |target|
      library = target.libraries.fetch(0).path
      assert_includes Open3.capture2("xcrun", "nm", library).first, " T _Init_adder"
      Open3.capture2("xcrun", "vtool", "-show-build", library).first[/platform (\S+)/, 1]
    end
    assert_equal({ "ios-arm64" => "IOS", "ios-arm64-simulator" => "IOSSIMULATOR" }, platforms)
  end

  # A build that runs a configure script asks the compiler for its target,
  # as mini_portile2 does, and passes that name to the script, which refuses
  # clang's triple for the Simulator. So the compiler answers with the host
  # in the phone Ruby's RbConfig, and still compiles for each slice.
  def test_an_ios_slices_compiler_gives_the_target_that_the_phones_ruby_has_for_its_host
    runtimes = real_runtimes("ios")
    gem = extconf_gem("named", <<~'RUBY', { "named.c" => "#include <ruby.h>\nvoid Init_named(void) {}\n" })
      require "mkmf"
      target = `#{RbConfig::CONFIG["CC"]} -v 2>&1`[/^Target: (.+)$/, 1]
      abort "the compiler's target is #{target}" unless target == RbConfig::CONFIG["host"]
      create_makefile("named/named")
    RUBY

    built = compile(runtimes, ios, { gem => Fledge::PathPackage.new(gem) })

    platforms = built.targets.transform_values do |target|
      Open3.capture2("xcrun", "vtool", "-show-build", target.libraries.fetch(0).path).first.scan(/(?:platform|minos) (\S+)/).flatten
    end
    assert_equal({ "ios-arm64" => %w[IOS 15.0], "ios-arm64-simulator" => %w[IOSSIMULATOR 15.0] }, platforms)
  end

  # A gem whose extconf.rb asks as examples/phone_extension does, and whose C code
  # asks the compiler. It holds both answers as text.
  WHICH_PHONE = <<~'RUBY'
    require "mkmf"
    require_relative "phone"
    File.write("answer.c", <<~C)
      #include <ruby.h>
      #ifdef __APPLE__
      #include <TargetConditionals.h>
      #endif
      #if defined(__ANDROID__)
      #define PHONE "Android"
      #elif TARGET_OS_SIMULATOR
      #define PHONE "the Simulator"
      #elif TARGET_OS_IOS
      #define PHONE "an iPhone"
      #endif
      void Init_phone(void) { rb_define_global_const("PHONE", rb_str_new_cstr("extconf.rb: #{phone.inspect.delete('"')}, C: " PHONE)); }
    C
    create_makefile("phone/phone")
  RUBY
  PHONE = File.expand_path("../../examples/phone_extension/phone.rb", __dir__)

  def test_a_gem_that_asks_as_the_example_knows_the_iphone_and_the_simulator
    assert_equal({ "ios-arm64" => "extconf.rb: iphone, C: an iPhone", "ios-arm64-simulator" => "extconf.rb: simulator, C: the Simulator" },
      which_phone(real_runtimes("ios"), ios))
  end

  def test_a_gem_that_asks_as_the_example_knows_each_android_phone
    runtimes = real_runtimes("android")
    android_ndk

    assert_equal({ "aarch64-linux-android" => "extconf.rb: arm64-v8a, C: Android", "x86_64-linux-android" => "extconf.rb: x86_64, C: Android" },
      which_phone(runtimes, android))
  end

  # What the gem answers on each target of +phone+.
  private def which_phone(runtimes, phone)
    gem = extconf_gem("phone", WHICH_PHONE, { "phone.rb" => File.read(PHONE) })
    compile(runtimes, phone, { gem => Fledge::PathPackage.new(gem) }).targets.transform_values do |target|
      File.binread(target.libraries.fetch(0).path)[/extconf\.rb: [\w -]+, C: [\w ]+/]
    end
  end

  # A phone runtime's rbconfig.rb records the folders of the computer that
  # built it: libffi's headers and library in CPPFLAGS and LDFLAGS, and
  # each library's folder as a --with-NAME-dir option, which mkmf would
  # search for every gem. What Ruby reads after the shim's tools keeps
  # every other flag and option, and the runtime's own folders.
  def test_the_folders_of_the_computer_that_built_a_runtime_leave_its_rbconfig
    arch = File.join(@dir, "lib", "ruby", "4.1.0", "arm64-darwin")
    FileUtils.mkdir_p(arch)
    built = "/Users/runner/work/Fledge/tmp/runtime/ios"
    File.write(File.join(arch, "rbconfig.rb"), <<~RUBY)
      module RbConfig
        TOPDIR = #{@dir.inspect}
        CONFIG = {
          "CPPFLAGS" => "-I#{built}/stub -I #{built}/libffi/include -I#{@dir}/include -D_REENTRANT $(DEFS) $(cppflags)",
          "LDFLAGS" => "-L. -framework Security -L#{built}/libffi/lib -fstack-protector-strong",
          "DLDFLAGS" => "-framework Security -L#{built}/libffi/lib",
          "configure_args" => " '--prefix=/' '--with-openssl-dir=#{built}/openssl' '--with-libffi-dir=#{built}/libffi' '--without-gmp' 'PKG_CONFIG=false'",
        }
        MAKEFILE_CONFIG = CONFIG.transform_values(&:dup)
      end
    RUBY
    shim = File.join(@dir, "tools.rb")
    File.write(shim, Fledge::MobileExtensions::TOOLS)
    script = 'require "json"; puts JSON.generate [RbConfig::CONFIG, RbConfig::MAKEFILE_CONFIG].map { |c| [*c.values_at("CPPFLAGS", "LDFLAGS", "DLDFLAGS"), c["configure_args"].shellsplit] }'

    output, status = Open3.capture2e({ "RUBYOPT" => nil, "RUBYLIB" => nil }, RbConfig.ruby, "--disable-gems", "-I", arch, "-r", shim, "-e", script)

    assert status.success?, output
    expected = [
      "-I#{@dir}/include -D_REENTRANT $(DEFS) $(cppflags)",
      "-L. -framework Security -fstack-protector-strong",
      "-framework Security ",
      %w[--prefix=/ --without-gmp PKG_CONFIG=false],
    ]
    assert_equal [expected, expected], JSON.parse(output)
  end

  # A phone runtime's rbconfig.rb records the folders of the computer that
  # built it, libffi's among them, which mkmf would search for every gem.
  # Where those folders still are, as where the runtime was built, the
  # ffi gem's extconf.rb found that libffi, and the app's link, which has
  # no such folder, failed (unable to find library -lffi). A libffi there
  # is found for the gem only when its build names the folder itself.
  # The libffi is a text stub ld64 links against, defining the function
  # for both slices.
  IOS_LIBFFI = <<~TBD
    --- !tapi-tbd
    tbd-version: 4
    targets: [ arm64-ios, arm64-ios-simulator ]
    install-name: '/usr/lib/libffi.dylib'
    exports:
      - targets: [ arm64-ios, arm64-ios-simulator ]
        symbols: [ _ffi_prep_closure_loc ]
    ...
  TBD

  def test_a_libffi_where_the_ios_runtime_was_built_is_not_found_for_an_extension
    flags = flags_with_the_runtime_builders_libffi(real_runtimes("ios"), ios, "libffi.tbd", IOS_LIBFFI)

    assert_equal %w[ios-arm64 ios-arm64-simulator], flags.keys
    flags.each { |slice, list| refute_includes list, "-lffi", slice }
  end

  def test_a_libffi_an_ios_gems_build_names_is_found
    flags = flags_with_the_runtime_builders_libffi(real_runtimes("ios"), ios, "libffi.tbd", IOS_LIBFFI, own: true)

    flags.each { |slice, list| assert_includes list, "-lffi", slice }
  end

  # The same on Android, where the libffi is a linker script that lld
  # reads as a library and that defines the function for any ABI.
  def test_a_libffi_where_the_android_runtime_was_built_is_not_found_for_an_extension
    runtimes = real_runtimes("android")
    android_ndk
    flags = flags_with_the_runtime_builders_libffi(runtimes, android, "libffi.so", "ffi_prep_closure_loc = 0;\n")

    assert_equal %w[aarch64-linux-android x86_64-linux-android], flags.keys
    flags.each { |abi, list| refute_includes list, "-lffi", abi }
  end

  def test_a_libffi_an_android_gems_build_names_is_found
    runtimes = real_runtimes("android")
    android_ndk
    flags = flags_with_the_runtime_builders_libffi(runtimes, android, "libffi.so", "ffi_prep_closure_loc = 0;\n", own: true)

    flags.each { |abi, list| assert_includes list, "-lffi", abi }
  end

  # Built as files, an Android extension is what a desktop's mkmf makes:
  # a shared object that keeps its own Init function, which Ruby's dln
  # looks up, and needs the runtime's libruby.so, which the app
  # has already loaded, for Ruby's C API. Having C++, it needs the
  # NDK's shared C++ runtime, which the app carries, as every C++
  # library of the app does; finds a library it links beside itself;
  # and aligns its LOAD segments for 16 KB pages.
  # It registers nothing and needs no Ruby file at its path: a link is
  # made there, where a desktop's RubyGems leaves its file.
  def test_an_android_extension_built_as_a_file_is_a_shared_object_with_its_own_init_function
    runtimes = real_runtimes("android")
    ndk = android_ndk
    adder = File.expand_path("../../test/fixtures/native_phone/gems/adder", __dir__)

    built = compile(runtimes, android, { path_gem(adder) => Fledge::PathPackage.new(path_gem(adder)) })

    readelf = File.join(ndk.bin, "llvm-readelf")
    machines = built.targets.to_h do |name, target|
      library = target.libraries.fetch(0)
      assert_equal ["adder/adder", ["app/vendor/cache/adder/lib/adder/adder.so"]], [library.feature, library.links]
      dynamic = Open3.capture2(readelf, "-d", "--dyn-syms", "-lW", library.path).first
      assert_match(/\d+ FUNC\s+GLOBAL\s+DEFAULT\s+\d+ Init_adder$/, dynamic, "#{name}: dln finds the extension's own Init function")
      assert_includes dynamic, "Shared library: [libruby.so]", "#{name}: Ruby is the runtime's"
      assert_includes dynamic, "Shared library: [libc++_shared.so]", "#{name}: the shared C++ runtime"
      assert_match(/\(RUNPATH\)\s+Library runpath: \[\$ORIGIN\]/, dynamic, "#{name}: what it links is found beside it")
      alignments = dynamic.lines.grep(/\A\s*LOAD\s/).map { |line| Integer(line.split.last) }
      assert_operator alignments.min, :>=, 16_384, "#{name}: aligned for 16 KB pages"
      [name, Open3.capture2(readelf, "-h", library.path).first[/Machine:\s+(.+)$/, 1]]
    end
    assert_equal({ "aarch64-linux-android" => "AArch64", "x86_64-linux-android" => "Advanced Micro Devices X86-64" }, machines)
  end

  # An extconf.rb may run strip on what it links, by that plain name, as
  # sassc 2.4.0's adds "strip -x $@" to mkmf's link off Apple's systems.
  # On a desktop that is the strip for the file; for Android it is the
  # NDK's, which reads the ABI's ELF, where this computer's refused it
  # ("Unable to recognise the format of the input file").
  def test_an_android_extconf_that_strips_its_library_strips_it_with_the_ndks_strip
    runtimes = real_runtimes("android")
    ndk = android_ndk
    extconf = "require \"mkmf\"\nMakeMakefile::LINK_SO << \"\\nstrip -x $@\"\ncreate_makefile(\"stripped/stripped\")\n"
    source = <<~C
      #include <ruby.h>
      static VALUE kept(VALUE self) { return Qtrue; }
      void Init_stripped(void) { rb_define_global_function("kept", kept, 0); }
    C
    gem = extconf_gem("stripped", extconf, { "stripped.c" => source })

    built = compile(runtimes, android, { gem => Fledge::PathPackage.new(gem) })

    locals = built.targets.transform_values do |target|
      symbols = Open3.capture2(File.join(ndk.bin, "llvm-nm"), "--defined-only", target.libraries.fetch(0).path).first
      symbols.lines.map(&:split).select { |fields| fields[-2] == "t" }.map(&:last)
    end
    assert_equal({ "aarch64-linux-android" => [], "x86_64-linux-android" => [] }, locals, "strip -x left no local symbol")
  end

  # A C extension over a C++ library names a desktop's C++ runtime
  # (-lstdc++); built as a file, it links the NDK's shared C++ runtime in
  # its place, as a C++ extension does.
  def test_an_android_c_extension_over_a_cpp_library_built_as_a_file_links_the_shared_cpp_runtime
    runtimes = real_runtimes("android")
    android_missing("test/fixtures/cmake_phone needs CMake on the PATH") unless cmake?
    ndk = android_ndk

    built = compile(runtimes, android, { tally_gem => Fledge::PathPackage.new(tally_gem) })

    readelf = File.join(ndk.bin, "llvm-readelf")
    built.targets.each do |name, target|
      dynamic = Open3.capture2(readelf, "-d", "--dyn-syms", target.libraries.fetch(0).path).first
      assert_includes dynamic, "Shared library: [libc++_shared.so]", "#{name}: the shared C++ runtime"
      assert_match(/UND\s+(?:_ZNSt|_Znwm|_ZdlPv|__gxx_personality)/, dynamic, "#{name}: the C++ runtime is not linked in")
      refute_match(/UND\s+tally_/, dynamic, "#{name}: the library's code is linked in")
    end
  end

  # A gem that builds SQLite builds its command-line program too, whose
  # shell.c calls system(), but for where SQLITE_NOHAVE_SYSTEM says that
  # there is none.
  def test_a_gem_that_builds_sqlites_program_compiles_for_ios
    runtimes = real_runtimes("ios")
    gem = extconf_gem("carried", <<~'RUBY', { "carried.c" => "#include <ruby.h>\nvoid Init_carried(void) {}\n", "shell.c" => <<~C })
      require "mkmf"
      abort "the program did not compile" unless system("#{RbConfig::CONFIG["CC"]} -Werror shell.c -o shell")
      create_makefile("carried/carried")
    RUBY
      #include <stdlib.h>
      int main(void) {
      #ifndef SQLITE_NOHAVE_SYSTEM
        return system("ls");
      #endif
        return 0;
      }
    C

    built = compile(runtimes, ios, { gem => Fledge::PathPackage.new(gem) })

    assert_equal %w[ios-arm64 ios-arm64-simulator], built.targets.keys
  end

  # pkg-config finds this computer's libraries, which no phone has, and a
  # library that a gem builds, such as sqlite3's SQLite, has a file for it
  # too, which its extconf.rb reads by its path and by its name. mini_portile2
  # puts the library's folder in LIBRARY_PATH, which a compiler for Android
  # doesn't read, and for which pkg-config leaves the folder out of its answer.
  PKG_CONFIG_EXTCONF = <<~'RUBY'
    require "mkmf"
    found = %w[theirs libffi openssl zlib].select { |name| pkg_config(name) }
    abort "pkg-config found #{found.join(' and ')}, a library of this computer's" unless found.empty?
    Dir.mkdir("built")
    cc, ar = RbConfig::CONFIG.values_at("CC", "AR")
    system("#{cc} -c own_library.c -o built/own.o") && system("#{ar} rcs built/libown.a built/own.o") or abort "the library did not compile"
    ENV["LIBRARY_PATH"] = File.expand_path("built")
    File.write("own.pc", "Name: own\nDescription: the gem's\nVersion: 1\nCflags: -DOWN=7\nLibs: -L#{File.expand_path('built')} -lown\n")
    abort "pkg-config can't read the gem's own.pc" unless pkg_config(File.expand_path("own.pc"))
    ENV["PKG_CONFIG_PATH"] = Dir.pwd
    abort "pkg-config can't find the gem's own.pc" unless pkg_config("own")
    create_makefile("packaged/packaged")
  RUBY

  def assert_pkg_config_finds_only_what_a_gem_built(phone)
    runtimes = real_runtimes(phone.name)
    missing(phone.name, "no pkg-config on the PATH") unless system("pkg-config", "--version", out: File::NULL, err: File::NULL)
    File.write(File.join(@dir, "theirs.pc"), "Name: theirs\nDescription: the developer's\nVersion: 1\nCflags:\nLibs:\n")
    gem = extconf_gem("packaged", PKG_CONFIG_EXTCONF, { "own_library.c" => "int own(void) { return 7; }\n", "packaged.c" => <<~C })
      #include <ruby.h>
      _Static_assert(OWN == 7, "own.pc's");
      int own(void);
      void Init_packaged(void) { rb_define_global_const("OWN", INT2FIX(own())); }
    C
    kept = ENV.fetch("PKG_CONFIG_PATH", nil)
    ENV["PKG_CONFIG_PATH"] = @dir

    built = compile(runtimes, phone, { gem => Fledge::PathPackage.new(gem) })

    assert_equal 2, built.targets.values.count { |target| target.libraries.size == 1 }
  ensure
    ENV["PKG_CONFIG_PATH"] = kept
  end

  def test_pkg_config_finds_only_what_a_gem_built_for_ios
    assert_pkg_config_finds_only_what_a_gem_built(ios)
  end

  def test_pkg_config_finds_only_what_a_gem_built_for_android
    android_ndk
    assert_pkg_config_finds_only_what_a_gem_built(android)
  end

  # The ffi gem's extconf.rb appends a makefile to the one mkmf wrote,
  # which builds its own libffi with configure, given the compiler only
  # in the environment, and adds the library to LOCAL_LIBS. This gem's
  # does the same with one C file: the library is built for each slice
  # by the phone's compiler, and linked with the extension.
  def test_a_library_an_extconf_adds_to_its_makefile_is_built_and_linked_for_each_ios_slice
    runtimes = real_runtimes("ios")
    gem = extconf_gem("twice", <<~RUBY, "twice.c" => <<~C, "lib.c" => "int twice_lib(int n) { return 2 * n; }\n", "lib.mk" => <<~MAKE)
      require "mkmf"
      create_makefile("twice/twice")
      File.open("Makefile", "a") { |makefile| makefile.puts "include $(srcdir)/lib.mk" }
    RUBY
      #include <ruby.h>
      int twice_lib(int n);
      static VALUE twice(VALUE self, VALUE n) { return INT2FIX(twice_lib(FIX2INT(n))); }
      void Init_twice(void) { rb_define_module_function(rb_define_module("Twice"), "twice", twice, 1); }
    C
      LIBTWICE = $(shell pwd)/libtwice/libtwice.a
      LOCAL_LIBS += "$(LIBTWICE)"
      $(OBJS): $(LIBTWICE)
      $(LIBTWICE):
      \tmkdir -p $(@D) && $$CC -c $(srcdir)/lib.c -o $(@D)/lib.o && $${AR:-ar} rcs $@ $(@D)/lib.o
    MAKE

    built = compile(runtimes, ios, { gem => Fledge::PathPackage.new(gem) })

    platforms = built.targets.transform_values do |target|
      library = target.libraries.fetch(0).path
      assert_includes Open3.capture2("xcrun", "nm", library).first, " T _twice_lib"
      Open3.capture2("xcrun", "vtool", "-show-build", library).first[/platform (\S+)/, 1]
    end
    assert_equal({ "ios-arm64" => "IOS", "ios-arm64-simulator" => "IOSSIMULATOR" }, platforms)
  end

  # test/fixtures/cmake_phone's extconf.rb runs CMake, which builds its C++
  # library from CMAKE_TOOLCHAIN_FILE for each slice, and the C
  # extension that links it is for that slice's platform, linked with
  # the C++ runtime its extconf.rb names.
  def test_a_cmake_library_an_extconf_builds_is_built_for_each_ios_slice
    runtimes = real_runtimes("ios")
    ios_missing("test/fixtures/cmake_phone needs CMake on the PATH") unless cmake?
    built = compile(runtimes, ios, { tally_gem => Fledge::PathPackage.new(tally_gem) })

    platforms = built.targets.transform_values do |target|
      library = target.libraries.fetch(0).path
      assert_includes Open3.capture2("xcrun", "otool", "-L", library).first, "/usr/lib/libc++.1.dylib", "the extension names the C++ runtime"
      Open3.capture2("xcrun", "vtool", "-show-build", library).first[/platform (\S+)/, 1]
    end
    assert_equal({ "ios-arm64" => "IOS", "ios-arm64-simulator" => "IOSSIMULATOR" }, platforms)
  end

  # A Rakefile shaped like digest-crc's runs an extconf.rb and make in
  # the folder of each extension, and leaves each where the gem's require
  # path ext finds it. For Android, its extensions are the shared objects
  # its own make links, as on a desktop: each exports its own Init
  # function, which Ruby's dln looks up, links the runtime's Ruby, and
  # aligns its LOAD segments for 16 KB pages. Nothing registers, and a
  # link is made where the build left each file, in the gem's ext
  # folder, which is a require path of the gem's.
  def test_the_extensions_a_rakefile_builds_for_android_are_shared_objects_with_their_own_init_functions
    runtimes = real_runtimes("android")
    ndk = android_ndk

    built = compile(runtimes, android, { rakesum_gem => Fledge::PathPackage.new(rakesum_gem) })

    readelf = File.join(ndk.bin, "llvm-readelf")
    machines = built.targets.to_h do |name, target|
      libraries = target.libraries.sort_by(&:feature)
      assert_equal [
        ["rakesum/adler/adler_ext", ["app/vendor/cache/rakesum/ext/rakesum/adler/adler_ext.so"]],
        ["rakesum/fletcher/fletcher_ext", ["app/vendor/cache/rakesum/ext/rakesum/fletcher/fletcher_ext.so"]],
],
        libraries.map { |library| [library.feature, library.links] }
      libraries.each do |library|
        dynamic = Open3.capture2(readelf, "-d", "--dyn-syms", "-lW", library.path).first
        own = "Init_#{File.basename(library.feature)}"
        assert_match(/\d+ FUNC\s+GLOBAL\s+DEFAULT\s+\d+ #{own}$/, dynamic, "#{name}: dln finds #{own}")
        assert_includes dynamic, "Shared library: [libruby.so]", "#{name}: Ruby is the runtime's"
        alignments = dynamic.lines.grep(/\A\s*LOAD\s/).map { |line| Integer(line.split.last) }
        assert_operator alignments.min, :>=, 16_384, "#{name}: aligned for 16 KB pages"
      end
      [name, Open3.capture2(readelf, "-h", libraries.first.path).first[/Machine:\s+(.+)$/, 1]]
    end
    assert_equal({ "aarch64-linux-android" => "AArch64", "x86_64-linux-android" => "Advanced Micro Devices X86-64" }, machines)
  end

  # For iOS too, the same Rakefile's extensions built as files are the
  # dynamic libraries its own make links: each, for its slice's
  # platform, links the runtime's OutfittedRuby.framework, looks up no
  # symbol in whatever image defines it, and exports its own Init
  # function, which Ruby's dln looks up. Nothing registers, and a link
  # is made where the build left each file, in the gem's ext folder.
  def test_the_extensions_a_rakefile_builds_for_ios_are_dynamic_libraries_with_their_own_init_functions
    runtimes = real_runtimes("ios")

    built = compile(runtimes, ios, { rakesum_gem => Fledge::PathPackage.new(rakesum_gem) })

    platforms = built.targets.to_h do |name, target|
      libraries = target.libraries.sort_by(&:feature)
      assert_equal [
        ["rakesum/adler/adler_ext", ["app/vendor/cache/rakesum/ext/rakesum/adler/adler_ext.bundle"]],
        ["rakesum/fletcher/fletcher_ext", ["app/vendor/cache/rakesum/ext/rakesum/fletcher/fletcher_ext.bundle"]],
],
        libraries.map { |library| [library.feature, library.links] }
      [
        name,
        libraries.map do |library|
          own = "_Init_#{File.basename(library.feature)}"
          assert_includes Open3.capture2("xcrun", "nm", "-g", "-U", "-j", library.path).first.split, own, "#{name}: dln finds #{own}"
          assert_includes Open3.capture2("xcrun", "otool", "-L", library.path).first, "@rpath/OutfittedRuby.framework/OutfittedRuby",
            "#{name}: Ruby is the runtime's"
          assert_empty Open3.capture2("xcrun", "nm", "-m", "-u", library.path).first.lines.grep(/dynamically looked up/),
            "#{name}: no symbol is looked up in whatever image defines it"
          header = Open3.capture2("xcrun", "otool", "-hv", library.path).first.lines.last.split
          [header[4], Open3.capture2("xcrun", "vtool", "-show-build", library.path).first[/platform (\S+)/, 1]]
        end.uniq,
]
    end
    assert_equal({ "ios-arm64" => [%w[DYLIB IOS]], "ios-arm64-simulator" => [%w[DYLIB IOSSIMULATOR]] }, platforms)
  end

  # A Rakefile that links a library for Ruby's ffi, as ffi-compiler's
  # tasks do with the compiler in CC, makes no extension of Ruby's: the
  # build finds the library it wrote in the gem, built for each slice,
  # and the path in the app where the gem looks for it, which the iOS
  # project makes a framework of its own (test/ios_libraries_test.rb).
  def test_a_library_for_ffi_a_rakefile_links_is_found_for_each_ios_slice
    runtimes = real_runtimes("ios")
    gem = rake_gem("thing", THING_RAKEFILE, files: { "thing.c" => "int thing(void) { return 1; }\n" })

    built = compile(runtimes, ios, { gem => Fledge::PathPackage.new(gem) })

    platforms = built.targets.transform_values do |target|
      library = target.ffi_libraries.fetch(0)
      assert_equal ["thing", "ext/libthing.so", ["app/vendor/cache/thing/ext/libthing.so"]], [library.gem, library.file, library.links]
      Open3.capture2("xcrun", "vtool", "-show-build", library.path).first[/platform (\S+)/, 1]
    end
    assert_equal({ "ios-arm64" => "IOS", "ios-arm64-simulator" => "IOSSIMULATOR" }, platforms)
  end

  # A Rakefile may build its library with Cargo, which compiles a crate's
  # procedural macros for this Mac in the same folder. The library is the
  # gem's, and the macros are nobody's.
  def test_a_library_a_rakefiles_cargo_builds_is_found_for_each_ios_slice_without_its_macros
    runtimes = real_runtimes("ios")
    slices = %w[ios-arm64 ios-arm64-simulator].to_h { |slice| [slice, Fledge::MobileExtensions::Rust.triple(slice)] }
    why = slices.values.filter_map { |triple| Fledge::MobileExtensions::Rust.lacking(triple, env: ENV.to_h) }.first
    missing("ios", "the gem #{why}") if why
    gem = rake_gem("thing", "task(:default) { sh 'cargo build --offline --release' }\n", files: {
      "Cargo.toml" => "[package]\nname = \"thing\"\nversion = \"1.0.0\"\nedition = \"2021\"\n\n[lib]\ncrate-type = [\"cdylib\"]\n\n" \
        "[dependencies]\nmacros = { path = \"macros\" }\n",
      "src/lib.rs" => "macros::nothing!();\n\n#[no_mangle]\npub extern \"C\" fn thing() -> i32 { 1 }\n",
      "macros/Cargo.toml" => "[package]\nname = \"macros\"\nversion = \"1.0.0\"\nedition = \"2021\"\n\n[lib]\nproc-macro = true\n",
      "macros/src/lib.rs" => "#[proc_macro]\npub fn nothing(_: proc_macro::TokenStream) -> proc_macro::TokenStream { Default::default() }\n",
    })

    built = compile(runtimes, ios, { gem => Fledge::PathPackage.new(gem) })

    built.targets.each do |slice, target|
      files = target.ffi_libraries.map(&:file)
      assert_includes files, "ext/target/#{slices.fetch(slice)}/release/libthing.dylib"
      assert_empty files.grep_v(%r{\Aext/target/#{slices.fetch(slice)}/})
    end
  end

  # ffi-compiler links with -bundle on every Apple system, through the
  # compiler in CC, and a Rakefile may link through rbconfig.rb's: on iOS
  # each comes out a dynamic library, the only binary a framework holds,
  # for the slice it was built for.
  def test_a_bundle_a_rakefile_links_for_ios_is_a_dynamic_library
    runtimes = real_runtimes("ios")
    rakefile = <<~'RAKEFILE'
      task :default do
        sh "#{ENV['CC']} -c thing.c -o thing.o"
        sh "#{ENV['CC']} -bundle -o libthing.bundle thing.o"
        sh "#{RbConfig::CONFIG['CC']} -bundle -o libother.bundle thing.o"
      end
    RAKEFILE
    gem = rake_gem("thing", rakefile, files: { "thing.c" => "int thing(void) { return 1; }\n" })

    built = compile(runtimes, ios, { gem => Fledge::PathPackage.new(gem) })

    kinds = built.targets.transform_values do |target|
      target.ffi_libraries.sort_by(&:file).map do |library|
        header = Open3.capture2("xcrun", "otool", "-hv", library.path).first.lines.last.split
        platform = Open3.capture2("xcrun", "vtool", "-show-build", library.path).first[/platform (\S+)/, 1]
        [library.file, header[4], platform]
      end
    end
    assert_equal({
      "ios-arm64" => [["ext/libother.bundle", "DYLIB", "IOS"], ["ext/libthing.bundle", "DYLIB", "IOS"]],
      "ios-arm64-simulator" => [["ext/libother.bundle", "DYLIB", "IOSSIMULATOR"], ["ext/libthing.bundle", "DYLIB", "IOSSIMULATOR"]],
    }, kinds)
  end

  # An extconf.rb may build a library for Ruby's ffi with mkmf, which
  # defines no Init function and links no libruby, as sassc's builds
  # libsass. On iOS it registers nothing and gets no Ruby file at its
  # path: it is a dynamic library for each slice, at the path where a
  # desktop's RubyGems copies it into the gem's lib/.
  def test_an_extconf_library_with_no_init_function_is_a_library_for_ffi_on_ios
    runtimes = real_runtimes("ios")
    extconf = "require \"mkmf\"\n$LIBRUBYARG = nil\ncreate_makefile(\"plain/libplain\")\n"
    gem = extconf_gem("plain", extconf, { "plain.c" => "int plain(void) { return 1; }\n" })

    built = compile(runtimes, ios, { gem => Fledge::PathPackage.new(gem) })

    kinds = built.targets.transform_values do |target|
      library = target.ffi_libraries.fetch(0)
      header = Open3.capture2("xcrun", "otool", "-hv", library.path).first.lines.last.split
      platform = Open3.capture2("xcrun", "vtool", "-show-build", library.path).first[/platform (\S+)/, 1]
      [library.file, library.links, header[4], platform]
    end
    links = ["app/vendor/cache/plain/lib/plain/libplain.bundle"]
    assert_equal({
      "ios-arm64" => ["lib/plain/libplain.bundle", links, "DYLIB", "IOS"],
      "ios-arm64-simulator" => ["lib/plain/libplain.bundle", links, "DYLIB", "IOSSIMULATOR"],
    }, kinds)
  end

  # A package may hold a library at the path its Rakefile writes, as
  # llhttp-ffi 0.5.1's holds one its author built on a Mac. Ruby's ffi
  # takes iOS for darwin, so a gem would ask dlopen for that library on
  # an iPhone: a build that leaves it as it was is refused, naming it.
  def test_a_macos_library_a_package_holds_and_its_rakefile_leaves_is_refused_for_ios
    runtimes = real_runtimes("ios")
    gem = rake_gem("thing", "task :default\n",
      files: { "thing.c" => "int thing(void) { return 1; }\n", "aarch64-darwin/libthing.bundle" => "" })
    folder = File.join(@dir, "gems", "thing", "ext")
    system("xcrun", "clang", "-bundle", "-o", File.join(folder, "aarch64-darwin", "libthing.bundle"), File.join(folder, "thing.c"),
      exception: true)

    error = assert_raises(Fledge::Error) { compile(runtimes, ios, { gem => Fledge::PathPackage.new(gem) }) }

    assert_includes error.message, "thing 1.0.0's Rakefile left ext/aarch64-darwin/libthing.bundle built for macOS, not iOS " \
      "(ios-arm64): the gem's package holds it, and its build did not replace it"
  end

  # On Android the library is an ELF shared object for each ABI, which
  # the NDK's clang, linking it directly with no flag of Fledge's,
  # aligns for 16 KB pages, as Google Play requires.
  def test_a_library_for_ffi_a_rakefile_links_is_found_for_each_android_abi_aligned_for_16_kb_pages
    runtimes = real_runtimes("android")
    ndk = android_ndk
    gem = rake_gem("thing", THING_RAKEFILE, files: { "thing.c" => "int thing(void) { return 1; }\n" })

    built = compile(runtimes, android, { gem => Fledge::PathPackage.new(gem) })

    readelf = File.join(ndk.bin, "llvm-readelf")
    machines = built.targets.to_h do |name, target|
      library = target.ffi_libraries.fetch(0)
      assert_equal ["ext/libthing.so", ["app/vendor/cache/thing/ext/libthing.so"]], [library.file, library.links]
      read = Open3.capture2(readelf, "-h", "-lW", library.path).first
      alignments = read.lines.grep(/\A\s*LOAD\s/).map { |line| Integer(line.split.last) }
      assert_operator alignments.min, :>=, 16_384, "#{name}: aligned for 16 KB pages"
      [name, read[/Machine:\s+(.+)$/, 1]]
    end
    assert_equal({ "aarch64-linux-android" => "AArch64", "x86_64-linux-android" => "Advanced Micro Devices X86-64" }, machines)
  end

  # A library for ffi in C++, linked as ffi-compiler links one, with the
  # CXX it is given and no flag of Fledge's: the NDK's clang++ links the
  # shared C++ runtime, so the library holds none of its own to export,
  # and the app carries the NDK's libc++_shared.so for each ABI beside
  # it, as Gradle's plugin packs it for a CMake build with c++_shared.
  def test_a_cpp_library_for_ffi_carries_the_ndks_shared_cpp_runtime_into_android
    runtimes = real_runtimes("android")
    ndk = android_ndk
    gem = rake_gem("thing", <<~'RAKEFILE', files: { "thing.cpp" => %(#include <string>\nextern "C" int thing(void) { return std::to_string(42).size(); }\n) })
      task :default do
        sh "#{ENV.fetch('CXX')} -shared -fPIC -o libthing.so thing.cpp"
      end
    RAKEFILE

    built = compile(runtimes, android, { gem => Fledge::PathPackage.new(gem) })
    project = File.join(@dir, "project")
    FileUtils.mkdir_p(ruby_root = File.join(project, "fledge"))
    libraries = Fledge::MobileProject::AndroidLibraries.new(built)
    libraries.call(project, ruby_root:)
    libraries.carry_cxx_runtime(project, ruby_root:)

    readelf = File.join(ndk.bin, "llvm-readelf")
    built.targets.each_value do |build|
      library = build.ffi_libraries.fetch(0).path
      assert_includes Open3.capture2(readelf, "--needed-libs", library).first, "libc++_shared.so", "#{build.target.name}: the shared C++ runtime"
      exported = Open3.capture2(readelf, "--dyn-syms", "-W", library).first.lines.reject { |line| line.include?(" UND ") }
      assert_empty exported.grep(/ (?:_ZNSt|_ZSt|__cxa_|__gxx_)/), "#{build.target.name}: exports no C++ runtime"
      assert_carries_stripped_cxx_runtime(ndk, project, build)
    end
    # Its license goes with it: the NDK's notice for the toolchain it
    # came from, after a header that names the files it covers.
    notice = File.read(File.join(ruby_root, "notices", "libc++_shared.txt"))
    assert_includes notice, "lib/arm64-v8a/libc++_shared.so and lib/x86_64/libc++_shared.so, among the app's native libraries"
    assert_includes notice, "#{File.basename(ndk.root)}, since a\nlibrary of the app's gems links it."
    assert notice.end_with?(File.read(File.join(ndk.bin, "..", "NOTICE"))), "the NDK's toolchain NOTICE, whole"
    assert_includes notice, "The libc++ library is dual licensed"
    linkage = Fledge::MobileProject::AndroidLinkage.new
    assert_empty linkage.problems(project, libraries.judged), "the shared C++ runtime the app carries counts"
  end

  # A library a gem's Rakefile links against one this computer has and
  # the app does not carry builds, and would fail when Ruby opens it on
  # the phone: the build reads what each library in the app needs, with
  # the NDK's own tools, and names it.
  def test_an_android_library_that_needs_one_the_app_does_not_carry_is_named
    runtimes = real_runtimes("android")
    ndk = android_ndk
    gem = rake_gem("thing", <<~'RAKEFILE', files: { "thing.c" => "int thing(void) { return 1; }\n" })
      require "tmpdir"
      task :default do
        elsewhere = Dir.mktmpdir
        sh "#{ENV.fetch('CC')} -shared -fPIC -o #{elsewhere}/libnowhere.so -x c #{File::NULL}"
        sh "#{ENV.fetch('CC')} -shared -fPIC -o libthing.so thing.c -L#{elsewhere} -Wl,--no-as-needed -lnowhere"
      end
    RAKEFILE

    built = compile(runtimes, android, { gem => Fledge::PathPackage.new(gem) })
    project = File.join(@dir, "project")
    FileUtils.mkdir_p(ruby_root = File.join(project, "fledge"))
    libraries = Fledge::MobileProject::AndroidLibraries.new(built)
    libraries.call(project, ruby_root:)
    linkage = Fledge::MobileProject::AndroidLinkage.new

    assert_equal [
"thing's ext/libthing.so needs libnowhere.so, which neither Android, nor Fledge's runtime, nor the app's own native " \
  "libraries provide, so the app could not load it on a phone. Build the gem so that it carries the library, or links it " \
  "statically, or, when the app's host adds it through its own Gradle dependencies, list it in fledge.kdl as " \
  "android { host-libraries \"libnowhere.so\" }.",
], linkage.problems(project, libraries.judged)
  end

  # What Android offers every app is the NDK's public libraries at the
  # runtime's API level, 34, whose stubs the NDK holds for each ABI, but
  # the system's own libc++.so, which no app may link
  # (Fledge::Linkage::System::LIBRARIES).
  def test_the_libraries_android_offers_every_app_are_the_ndks_stubs_for_api_34
    ndk = android_ndk
    pattern = Fledge::Linkage::System::LIBRARIES.fetch("android").first
    %w[aarch64-linux-android x86_64-linux-android].each do |triple|
      stubs = Dir.children(File.join(ndk.bin, "..", "sysroot", "usr", "lib", triple, "34")).grep(/\.so\z/).sort - ["libc++.so"]
      assert_equal stubs, stubs.grep(pattern), triple
      refute_match pattern, "libc++.so", triple
      assert_equal stubs.size, pattern.source.count("|") + 1, "#{triple}: one name in the pattern for each stub"
    end
  end

  # A Rakefile that compiles with this computer's own compiler, not the
  # phone's in CC, builds a library no phone loads: refused by name.
  def test_a_library_a_rakefile_builds_for_this_computer_is_refused_for_android
    runtimes = real_runtimes("android")
    android_ndk
    gem = rake_gem("thing", <<~RAKEFILE, files: { "thing.c" => "int thing(void) { return 1; }\n" })
      task :default do
        sh "cc -shared -fPIC -o libthing.so thing.c"
      end
    RAKEFILE

    error = assert_raises(Fledge::Error) { compile(runtimes, android, { gem => Fledge::PathPackage.new(gem) }) }

    assert_match(%r{thing 1\.0\.0's Rakefile built ext/libthing\.so for (?:Linux \S+|no Android system), not Android arm64-v8a \(aarch64-linux-android\)\.},
      error.message)
  end

  # Ruby's ffi takes Android for linux, so a library for a desktop's
  # Linux that a package holds, left as it was, is refused too.
  def test_a_linux_library_a_package_holds_and_its_rakefile_leaves_is_refused_for_android
    runtimes = real_runtimes("android")
    android_ndk
    skip "a library for a desktop's Linux is compiled on Linux" unless Fledge::Platform.local.os == "linux"
    gem = rake_gem("thing", "task :default\n",
      files: { "thing.c" => "int thing(void) { return 1; }\n", "x86_64-linux/libthing.so" => "" })
    folder = File.join(@dir, "gems", "thing", "ext")
    system("cc", "-shared", "-fPIC", "-o", File.join(folder, "x86_64-linux", "libthing.so"), File.join(folder, "thing.c"), exception: true)

    error = assert_raises(Fledge::Error) { compile(runtimes, android, { gem => Fledge::PathPackage.new(gem) }) }

    assert_match(%r{thing 1\.0\.0's Rakefile left ext/x86_64-linux/libthing\.so built for Linux \S+, not Android arm64-v8a}, error.message)
  end

  # A package may hold its library for ffi already built for each of
  # the phone's ABIs, which its Rakefile leaves as it was: each target
  # takes its own ABI's, read with the NDK's llvm-readelf, and carries
  # it as it carries one the Rakefile built.
  def test_the_libraries_a_package_holds_for_each_android_abi_are_libraries_for_ffi
    runtimes = real_runtimes("android")
    ndk = android_ndk
    gem = rake_gem("thing", "task :default\n",
      files: { "thing.c" => "int thing(void) { return 1; }\n", "aarch64-linux/libthing.so" => "", "x86_64-linux/libthing.so" => "" })
    folder = File.join(@dir, "gems", "thing", "ext")
    %w[aarch64 x86_64].each do |arch|
      system(File.join(ndk.bin, "#{arch}-linux-android34-clang"), "-shared", "-fPIC", "-o", File.join(folder, "#{arch}-linux", "libthing.so"),
        File.join(folder, "thing.c"), exception: true)
    end

    built = compile(runtimes, android, { gem => Fledge::PathPackage.new(gem) })

    found = built.targets.transform_values { |target| target.ffi_libraries.map { |library| [library.file, library.links] } }
    assert_equal(%w[aarch64 x86_64].to_h do |arch|
      ["#{arch}-linux-android", [["ext/#{arch}-linux/libthing.so", ["app/vendor/cache/thing/ext/#{arch}-linux/libthing.so"]]]]
    end, found)
  end

  # A Rakefile requires the gems its gem depends on, as ffi-compiler's
  # require ffi, whose extension must be this computer's to load: the
  # build has each on its load path, compiled for this computer. This
  # one names its library by what the adder gem's C extension adds.
  def test_a_rakefile_requires_a_gem_its_gem_depends_on_compiled_for_this_computer
    runtimes = real_runtimes("android")
    android_ndk
    adder = File.expand_path("../../test/fixtures/native_phone/gems/adder", __dir__)
    gem = rake_gem("thing", <<~'RAKEFILE', files: { "thing.c" => "int thing(void) { return 1; }\n" }, dependencies: ["adder"])
      require "adder"
      task :default do
        sh "#{RbConfig::CONFIG['CC']} -shared -o lib#{Adder.add(2, 3)}.so thing.c"
      end
    RAKEFILE

    built = compile(runtimes, android, { gem => Fledge::PathPackage.new(gem) },
      dependencies: { path_gem(adder) => Fledge::PathPackage.new(path_gem(adder)) })

    assert_equal({ "aarch64-linux-android" => ["ext/lib5.so"], "x86_64-linux-android" => ["ext/lib5.so"] },
      built.targets.transform_values { |target| target.ffi_libraries.map(&:file) })
  end

  # A phone's program can't run on the computer that builds, so mkmf
  # finds a value by compiling alone, as in any cross build, and each
  # target gets its own answer: char is signed on x86-64 Android and
  # iOS and unsigned on AArch64 Android, and long double takes 16 bytes
  # on Android and 8 on iOS. The extension compiles only where mkmf's
  # answers are its compiler's, and try_run refuses, as mkmf refuses it
  # in a cross build.
  def test_mkmf_gives_each_android_targets_own_answers
    runtimes = real_runtimes("android")
    android_ndk
    gem = extconf_gem("checks", CHECKS_EXTCONF, { "checks.c" => CHECKS_SOURCE })

    built = compile(runtimes, android, { gem => Fledge::PathPackage.new(gem) })

    assert_equal %w[aarch64-linux-android x86_64-linux-android], built.targets.keys
  end

  def test_mkmf_gives_each_ios_targets_own_answers
    runtimes = real_runtimes("ios")
    gem = extconf_gem("checks", CHECKS_EXTCONF, { "checks.c" => CHECKS_SOURCE })

    built = compile(runtimes, ios, { gem => Fledge::PathPackage.new(gem) })

    assert_equal %w[ios-arm64 ios-arm64-simulator], built.targets.keys
  end

  # A Rakefile's Ruby loads RubyGems, and with it the phone's rbconfig.rb,
  # before the shim, unlike an extconf.rb's.
  def test_mkmf_that_a_rakefile_runs_gives_each_android_targets_own_answers
    runtimes = real_runtimes("android")
    android_ndk
    rakefile = 'task(:default) { ruby "extconf.rb"; sh "make" }'
    gem = rake_gem("checks", rakefile, files: { "extconf.rb" => CHECKS_EXTCONF, "checks.c" => CHECKS_SOURCE })

    built = compile(runtimes, android, { gem => Fledge::PathPackage.new(gem) })

    assert_equal %w[aarch64-linux-android x86_64-linux-android], built.targets.keys
  end

  # A compiler takes no path with a space: a shell splits $CC there, as
  # a configure script runs it, and mkmf and make get the compiler's path
  # as it is. So a build whose NDK, runtime, and folder have spaces gives
  # each a name without one (Fledge::MobileExtensions::SpacelessNames),
  # and makes the library it makes without them, but for what the
  # compiler records of itself.
  def test_android_extensions_are_the_same_when_the_ndk_runtime_and_build_folder_have_spaces
    runtimes = real_runtimes("android")
    ndk = android_ndk
    spaced = spaced_folder
    link = File.join(spaced, "Android Sdk")
    link_folder(ndk.root, link)
    gem = configured_gem

    built = compile(runtimes, android, { gem => Fledge::PathPackage.new(gem) }, folder: spaced, ndk_root: link) { nil }
    there = built.targets.transform_values { |target| stripped(ndk, target.libraries.fetch(0).path) }
    plain = compile(runtimes, android, { gem => Fledge::PathPackage.new(gem) })

    assert_equal plain.targets.transform_values { |target| stripped(ndk, target.libraries.fetch(0).path) }, there
  end

  def test_ios_extensions_compile_when_the_runtime_and_build_folder_have_spaces
    runtimes = real_runtimes("ios")
    gem = configured_gem

    built = compile(runtimes, ios, { gem => Fledge::PathPackage.new(gem) }, folder: spaced_folder) { nil }

    assert_equal %w[ios-arm64 ios-arm64-simulator], built.targets.keys
  end

  # A program may write its temporary folder's path unquoted, so where
  # the computer's has a space, each build gets one without.
  def test_a_rakefile_reads_a_temporary_folder_with_no_space_for_android
    runtimes = real_runtimes("android")
    android_ndk
    gem = rake_gem("thing", <<~'RAKEFILE', files: { "thing.c" => "int thing(void) { return 1; }\n" })
      require "tmpdir"
      task(:default) { sh "#{ENV.fetch('CC')} -shared -fPIC -o libthing.so thing.c -L#{Dir.tmpdir}" }
    RAKEFILE

    unpack_shared_runtimes(runtimes, android)
    built = with_temporary_folder(spaced_folder) { compile(runtimes, android, { gem => Fledge::PathPackage.new(gem) }) }

    assert_equal %w[aarch64-linux-android x86_64-linux-android], built.targets.keys
  end

  CHECKS_EXTCONF = <<~RUBY
    require "mkmf"
    abort "no size of long double" unless check_sizeof("long double")
    abort "no signedness of char" unless check_signedness("char")
    begin
      try_run("int main(void) { return 0; }")
      abort "try_run ran a program"
    rescue RuntimeError => e
      abort e.message unless e.message.include?("cross compiling")
    end
    create_makefile("checks/checks")
  RUBY

  CHECKS_SOURCE = <<~C
    #include <ruby.h>
    _Static_assert(SIZEOF_LONG_DOUBLE == sizeof(long double), "the size is the target's");
    _Static_assert((SIGNEDNESS_OF_CHAR < 0) == ((char)-1 < 0), "the signedness is the target's");
    void Init_checks(void) {}
  C

  # A Rakefile that links a library with the compiler in CC, as
  # ffi-compiler's tasks do.
  THING_RAKEFILE = <<~'RAKEFILE'
    task :default do
      sh "#{RbConfig::CONFIG['CC']} -c thing.c -o thing.o"
      sh "#{RbConfig::CONFIG['CC']} -shared -o libthing.so thing.o"
    end
  RAKEFILE

  # A Rakefile that builds nothing, as the mkrf_conf scripts that install
  # a gem's dependencies leave behind, has no extension to ship.
  def test_a_rakefile_that_builds_nothing_gives_no_extension
    runtimes = real_runtimes("ios")
    gem = rake_gem("quiet", "task :default\n")

    built = compile(runtimes, ios, { gem => Fledge::PathPackage.new(gem) })

    assert_equal({ "ios-arm64" => [], "ios-arm64-simulator" => [] }, built.targets.transform_values(&:libraries))
  end

  # An iOS extension whose link takes a static library from outside its
  # gem, as sdl_demo's takes libSDL3.a, whose functions the host's main.m
  # calls too, is still a file: the static library becomes a dynamic
  # library of its own for each slice, with every member in it and its
  # framework's install name, and the extension links that in place of
  # the archive, so the app, which links the same framework, holds one
  # copy of the library. Nothing registers.
  def test_an_ios_extension_links_a_static_library_from_outside_its_gem_as_a_dynamic_library
    runtimes = real_runtimes("ios")
    outside = File.join(@dir, "outside")
    { "ios-arm64" => "iphoneos", "ios-arm64-simulator" => "iphonesimulator" }.each do |slice, sdk|
      folder = File.join(outside, slice)
      FileUtils.mkdir_p(folder)
      File.write(File.join(folder, "out.c"), "int out_answer(void) { return 42; }\n")
      triple = slice.end_with?("simulator") ? "arm64-apple-ios15.0-simulator" : "arm64-apple-ios15.0"
      system("xcrun", "--sdk", sdk, "clang", "-target", triple, "-c", "out.c", "-o", "out.o", chdir: folder, exception: true)
      system("ar", "rcs", "libout.a", "out.o", chdir: folder, exception: true)
    end
    gem = extconf_gem("outward", <<~RUBY, "outward.c" => <<~C)
      require "mkmf"
      slice = RbConfig::CONFIG.fetch("CC").include?("-simulator") ? "ios-arm64-simulator" : "ios-arm64"
      $LOCAL_LIBS << " #{outside}/\#{slice}/libout.a"
      create_makefile("outward/outward")
    RUBY
      #include <ruby.h>
      int out_answer(void);
      static VALUE answer(VALUE self) { return INT2FIX(out_answer()); }
      void Init_outward(void) { rb_define_module_function(rb_define_module("Outward"), "answer", answer, 0); }
    C

    built = compile(runtimes, ios, { gem => Fledge::PathPackage.new(gem) })

    built.targets.each do |name, target|
      extension = target.libraries.fetch(0).path
      out = target.foreign_libraries.fetch(0)
      assert_equal "libout.a", out.file
      linked = Open3.capture2("xcrun", "otool", "-L", extension).first
      assert_includes linked, "@rpath/fledgelib.out.framework/fledgelib.out", "#{name}: the extension links the library's framework"
      refute_includes Open3.capture2("xcrun", "nm", "-g", "-U", "-j", extension).first.split, "_out_answer", "#{name}: no copy of its own"
      assert_includes Open3.capture2("xcrun", "otool", "-D", out.path).first, "@rpath/fledgelib.out.framework/fledgelib.out", name
      assert_includes Open3.capture2("xcrun", "nm", "-g", "-U", "-j", out.path).first.split, "_out_answer", "#{name}: the library exports it"
    end
  end

  # Asserts that +project+'s jniLibs folder for +build+'s ABI holds the
  # NDK's own libc++_shared.so for that ABI, stripped as llvm-strip
  # --strip-unneeded strips it, as every other library placed there is.
  def assert_carries_stripped_cxx_runtime(ndk, project, build)
    runtime = File.join(ndk.bin, "..", "sysroot", "usr", "lib", build.target.name, "libc++_shared.so")
    carried = File.join(project, "src", "main", "jniLibs", build.target.abi, "libc++_shared.so")
    assert_path_exists carried, "#{build.target.name}: libc++_shared.so in jniLibs"
    stripped = File.join(@dir, "stripped-#{build.target.abi}.so")
    FileUtils.cp(runtime, stripped)
    assert system(File.join(ndk.bin, "llvm-strip"), "--strip-unneeded", stripped), "llvm-strip strips #{runtime}"
    assert_operator File.size(stripped), :<, File.size(runtime), "#{build.target.name}: the NDK's runtime has what stripping leaves out"
    assert_equal File.binread(stripped), File.binread(carried), "#{build.target.name}: the NDK's own, for its ABI, stripped"
  end

  # The runtimes the tests share unpack into the temporary folder the
  # first time one is read, so a test that changes that folder reads them
  # first, or they would go with its own.
  def unpack_shared_runtimes(runtimes_dir, phone)
    runtimes = Fledge::Runtimes.new(folder: runtimes_dir, unchecked: true)
    [phone, Fledge::Platform.local].each { |each| shared_runtime(runtimes, each) }
  end

  # A gem whose extconf.rb runs a configure script that builds a library
  # with $CC and, where the target has one, $AR, as libffi's does.
  def configured_gem
    extconf_gem("configured", <<~'RUBY', { "configure" => <<~SH, "lib.c" => "int twice_lib(int n) { return 2 * n; }\n", "configured.c" => <<~C })
      require "mkmf"
      abort "configure failed" unless system("sh", "configure")
      $LOCAL_LIBS << " #{Dir.pwd}/libtwice.a"
      create_makefile("configured/configured")
    RUBY
      $CC -c lib.c -o lib.o && ${AR:-ar} rcs libtwice.a lib.o
    SH
      #include <ruby.h>
      int twice_lib(int n);
      static VALUE twice(VALUE self, VALUE n) { return INT2FIX(twice_lib(FIX2INT(n))); }
      void Init_configured(void) { rb_define_global_function("twice", twice, 1); }
    C
  end

  # The bytes of the library at +path+ with no symbols, debugging
  # information, or build ID, which record where it was compiled.
  def stripped(ndk, path)
    into = "#{path}.stripped"
    system(File.join(ndk.bin, "llvm-objcopy"), "--strip-all", "--remove-section=.note.gnu.build-id", path, into, exception: true)
    File.binread(into)
  end

  def tally_gem
    folder = File.expand_path("../../test/fixtures/cmake_phone/gems/tally", __dir__)
    Fledge::PathGem.new(name: "tally", version: "1.0.0", folder:, app_path: "vendor/cache/tally", glob: "{,*,*/*}.gemspec", inside: true)
  end

  def rakesum_gem
    folder = File.expand_path("../fixtures/rake_phone/gems/rakesum", __dir__)
    Fledge::PathGem.new(name: "rakesum", version: "1.0.0", folder:, app_path: "vendor/cache/rakesum", glob: "{,*,*/*}.gemspec", inside: true)
  end

  # A path gem +name+ whose gemspec names ext/NAME/extconf.rb, with
  # +extconf+ and +files+ in ext/NAME/.
  def extconf_gem(name, extconf, files = {})
    folder = File.join(@dir, "gems", name)
    FileUtils.mkdir_p(File.join(folder, "ext", name))
    File.write(File.join(folder, "ext", name, "extconf.rb"), extconf)
    files.each { |file, text| File.write(File.join(folder, "ext", name, file), text) }
    File.write(File.join(folder, "#{name}.gemspec"), <<~RUBY)
      Gem::Specification.new do |spec|
        spec.name = #{name.inspect}
        spec.version = "1.0.0"
        spec.authors = ["Kerrick Long"]
        spec.summary = "An extconf.rb's extension"
        spec.files = #{(["ext/#{name}/extconf.rb"] + files.keys.map { |file| "ext/#{name}/#{file}" }).inspect}
        spec.extensions = ["ext/#{name}/extconf.rb"]
      end
    RUBY
    Fledge::PathGem.new(name:, version: "1.0.0", folder:, app_path: "vendor/cache/#{name}", glob: "{,*,*/*}.gemspec", inside: true)
  end

  # A path gem +name+ whose gemspec names ext/Rakefile, with +rakefile+
  # and +files+ in ext/, which depends on the gems +dependencies+ names.
  def rake_gem(name, rakefile, files: {}, dependencies: [])
    folder = File.join(@dir, "gems", name)
    FileUtils.mkdir_p(File.join(folder, "ext"))
    File.write(File.join(folder, "ext", "Rakefile"), rakefile)
    files.each do |file, text|
      FileUtils.mkdir_p(File.dirname(File.join(folder, "ext", file)))
      File.write(File.join(folder, "ext", file), text)
    end
    File.write(File.join(folder, "#{name}.gemspec"), <<~RUBY)
      Gem::Specification.new do |spec|
        spec.name = #{name.inspect}
        spec.version = "1.0.0"
        spec.authors = ["Kerrick Long"]
        spec.summary = "A Rakefile's extension"
        spec.files = #{(['ext/Rakefile'] + files.keys.map { |file| "ext/#{file}" }).inspect}
        spec.extensions = ["ext/Rakefile"]
        #{dependencies.map { |dependency| "spec.add_dependency #{dependency.inspect}" }.join("\n")}
      end
    RUBY
    Fledge::PathGem.new(name:, version: "1.0.0", folder:, app_path: "vendor/cache/#{name}", glob: "{,*,*/*}.gemspec", inside: true)
  end

  def cmake?
    system("cmake", "--version", out: File::NULL, err: File::NULL) || false
  end

  def path_gem(folder)
    Fledge::PathGem.new(name: "adder", version: "1.0.0", folder:, app_path: "vendor/cache/adder", glob: "{,*,*/*}.gemspec", inside: true)
  end

  # The probe gem's extension, compiled for +phone+ where the folder the
  # runtime's build gave Ruby's configure for libffi holds a libffi, as
  # on the computer that built the runtime: +library+, named +name+,
  # defines ffi_prep_closure_loc for the phone. The libffi folder each
  # rbconfig.rb records is moved to that one. With +own+, the gem's build
  # names that folder itself (--with-ffi-dir).
  def flags_with_the_runtime_builders_libffi(runtimes, phone, name, library, own: false)
    libffi = File.join(@dir, "built", "libffi")
    FileUtils.mkdir_p([File.join(libffi, "include"), File.join(libffi, "lib")])
    File.write(File.join(libffi, "include", "ffi.h"), "int ffi_prep_closure_loc(void);\n")
    File.write(File.join(libffi, "lib", name), library)
    # The build names this folder in flags, which mkmf splits at a space,
    # so where the temporary folder has one, it goes by another name.
    libffi = names.link(libffi)
    gem = extconf_gem("probe", <<~RUBY, "probe.c" => "#include <ruby.h>\nvoid Init_probe(void) { rb_define_module(\"Probe\"); }\n")
      require "mkmf"
      dir_config("ffi")
      have_header("ffi.h") && have_library("ffi", "ffi_prep_closure_loc", ["ffi.h"])
      create_makefile("probe/probe")
    RUBY
    build_args = own ? { "probe" => ["--with-ffi-dir=#{libffi}"] } : {}
    built = compile(runtimes, phone, { gem => Fledge::PathPackage.new(gem) }, build_args:) do |root|
      Dir.glob(File.join(root, "**", "rbconfig.rb")).each do |rbconfig|
        text = File.read(rbconfig)
        recorded = text[/--with-libffi-dir=([^' ]+)/, 1] or flunk "#{rbconfig} records no libffi folder"
        # A runtime records POSIX paths, since no Windows computer builds
        # one, and Windows reads such a path on the current drive.
        File.write(rbconfig, text.gsub(recorded, libffi.sub(/\A[A-Za-z]:/, "")))
      end
    end
    built.targets.transform_values { |target| target.libraries.flat_map(&:flags) }
  end

  # Compiles +packages+ for +phone+ against its runtime in +runtimes_dir+.
  # With a block, the runtime is a copy of this test's own, which the block
  # is given the root of to change; without one, it is the copy that every
  # test of the process shares, which no test may change (#teardown). This
  # computer's runtime, whose Ruby runs mkmf, is that shared copy too.
  def compile(runtimes_dir, phone, packages, build_args: {}, dependencies: {}, folder: @dir, ndk_root: nil)
    env = ENV.to_h.merge("FLEDGE_RUNTIME_DIR" => runtimes_dir)
    runtimes = Fledge::Runtimes.new(folder: runtimes_dir, unchecked: !env["FLEDGE_RUNTIME_DIR_UNCHECKED"].to_s.empty?)
    root = block_given? ? changeable_runtime(runtimes, phone, folder) { |own| yield own } : shared_runtime(runtimes, phone)
    host = Fledge::Platform.local
    log = StringIO.new
    Fledge::MobileExtensions.new(platform: phone, packages:, build_args:, host:, runtimes:, work: File.join(folder, "work"), log:,
      gem_dir: "lib/ruby/gems/4.1.0+5", env:, dependencies:, host_tree: shared_runtime(runtimes, host), ndk_places: ndk_places(ndk_root), names:).call(root)
  rescue Fledge::Error => e
    raise Fledge::Error, "#{e.message}\n#{log&.string}"
  end

  private def ndk_places(root)
    return PhoneBuilds.ndk_places unless root

    Fledge::MobileExtensions::NDK::Places.new(folder: root, variable: "ANDROID_NDK_ROOT")
  end

  # The root of the runtime of +phone+ unpacked for the whole process.
  private def shared_runtime(runtimes, phone)
    tree = UnpackedRuntimes.current.tree(runtimes.archive(phone))
    (@shared ||= []) << tree
    tree.root
  end

  # The root of the runtime of +phone+ unpacked for this test alone, which
  # the block changes.
  private def changeable_runtime(runtimes, phone, folder)
    tree = File.join(folder, "tree")
    Fledge::Archive.unpack(runtimes.archive(phone), into: tree)
    root = File.join(tree, Dir.children(tree).first)
    yield root
    root
  end
end
