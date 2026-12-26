# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/debian_package"
require_relative "support/llvm_mingw_release"
require_relative "support/musl_toolchain"
require "fledge/native_build/linux_tools"
require "json"
require "open3"

# The tools that Fledge::NativeBuild::LinuxTools gives a gem's build for
# Linux, with stand-ins for llvm-mingw's that print what they are run with.
# A shell runs each, as a Makefile's recipe does.
class NativeBuildLinuxToolsTest < Minitest::Test
  PRINT = "require \"json\"\nputs JSON.generate([File.basename($0, \".rb\"), ARGV])\n"

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @folder = File.join(@dir, "folder")
    # macOS and Linux run scripts.
    @computer = Fledge::Platform.find("arm64-darwin")
    printing = %w[clang++ ld.lld llvm-nm llvm-ranlib llvm-strip].to_h { |name| [name, PRINT] }
    @pins = LlvmMingwRelease.write(@folder, @computer, programs: { "clang" => PRINT, "llvm-ar" => DebianPackage::LLVM_AR, **printing })
    @ruby = File.join(@dir, "target")
    compile_for("x86_64-linux")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def compile_for(name)
    @platform = Fledge::Platform.find(name)
    @files = DebianPackage.write(@folder, @platform)
  end

  def environment
    runtimes = Fledge::Runtimes.new(folder: @folder, cache_home: File.join(@dir, "cache"))
    @environment ||= Fledge::NativeBuild::LinuxTools.new(platform: @platform, computer: @computer, runtimes:, work: File.join(@dir, "work"),
      log: StringIO.new, pins: @pins, files: @files).environment(@ruby, ENV.fetch("PATH"))
  end

  # What the tool +name+ is started as, by a shell that finds it on the
  # build's PATH.
  def started(name, *)
    folder = environment.fetch("PATH").split(File::PATH_SEPARATOR).first
    out, err, status = Open3.capture3("sh", File.join(folder, name), *)
    assert_predicate status, :success?, err
    JSON.parse(out)
  end

  def system_files
    Dir.glob(File.join(@dir, "cache", "fledge", "runtimes", "tools", "*", "unpacked")).first
  end

  # llvm-mingw's clang would take Windows' C++ library and unwinder.
  def test_each_compiler_compiles_for_the_platform_with_gccs_libraries_and_the_systems_files
    { "clang" => %w[cc gcc x86_64-linux-gnu-gcc], "clang++" => %w[c++ g++ x86_64-linux-gnu-g++] }.each do |compiler, names|
      names.each do |name|
        program, arguments = started(name, "-c", "a b.c")

        assert_equal compiler, program, name
        assert_equal ["--target=x86_64-linux-gnu", "--sysroot=#{system_files}", "-fuse-ld=lld", "-rtlib=libgcc", "-unwindlib=libgcc", "-stdlib=libstdc++"], arguments.first(6)
        assert_includes arguments, "-ffile-prefix-map=#{File.join(@dir, 'work')}=/build"
        assert_equal ["-c", "a b.c"], arguments.last(2)
      end
    end
  end

  # ARM64's default runtime needs a newer glibc than the system's files have,
  # so mkmf's links find none of what its libruby asks of one.
  def test_a_link_for_arm64_passes_over_what_libruby_needs_of_a_newer_glibc
    compile_for("aarch64-linux")

    _, arguments = started("cc", "a.o")

    assert_equal "--target=aarch64-linux-gnu", arguments.first
    assert_includes arguments, "-Wl,--allow-shlib-undefined"
    assert_equal ["ld.lld", ["-m", "aarch64linux", "--sysroot=#{system_files}"]], started("aarch64-linux-gnu-ld")
  end

  # Rust makes no shared library for musl unless it is told to, and a build on
  # musl has each link search the runtime's libraries.
  def test_a_build_for_musl_searches_the_runtimes_libraries_and_has_rust_make_a_shared_one
    @platform = Fledge::Platform.find("aarch64-linux-musl")
    @files = MuslToolchain.write(@folder, @platform)

    _, arguments = started("cc", "a.o")

    assert_equal "--target=aarch64-linux-musl", arguments.first
    assert_includes arguments, "--gcc-toolchain=#{system_files}"
    assert_equal "-L#{File.join(@ruby, 'lib')}", arguments.last
    wrapper = environment.fetch("RUSTC_WRAPPER")
    commands = [["--target", "aarch64-unknown-linux-musl"], ["--crate-name", "build_script_build"]]
    options = commands.map { |arguments| Open3.capture2("sh", wrapper, "echo", *arguments).first.split }
    assert_equal [[*commands.first, "-C", "target-feature=-crt-static"], commands.last], options
  end

  # rbconfig.rb records gcc-ar, gcc-nm, and gcc-ranlib.
  def test_the_other_tools_have_the_names_that_gcc_gives_them
    { "gcc-nm" => "llvm-nm", "x86_64-linux-gnu-gcc-ranlib" => "llvm-ranlib", "strip" => "llvm-strip", "x86_64-linux-gnu-strip" => "llvm-strip" }.each do |name, program|
      assert_equal [program, ["a.o"]], started(name, "a.o"), name
    end
  end

  # libtool and a kernel module's Makefile call the linker themselves.
  def test_the_linker_is_told_the_platforms_format
    assert_equal %w[x86_64-linux-gnu-ld x86_64-linux-gnu-as x86_64-linux-gnu], environment.values_at("LD", "AS", "FLEDGE_TRIPLE")
    assert_equal ["ld.lld", ["-m", "elf_x86_64", "--sysroot=#{system_files}", "a.o"]], started("x86_64-linux-gnu-ld", "a.o")
  end

  # llvm-mingw's linker for Windows has no zlib, and a link leaves debugging
  # information out.
  def test_debugging_information_is_not_compressed_and_an_empty_argument_stays
    _, arguments = started("cc", "a.o", "-Wl,--compress-debug-sections=zlib", "-DEMPTY=", "", "-Wl,--no-as-needed")

    assert_equal ["a.o", "-DEMPTY=", "", "-Wl,--no-as-needed"], arguments.last(4)
    assert_includes arguments, "-Wl,--strip-debug"
  end

  # RubyGems gives a gem's configure script no --host, and a build that gives
  # one means it.
  def test_a_configure_script_that_was_told_of_no_host_compiles_for_the_platform
    answers = ["", "other"].map do |given|
      script = "host_alias=#{given}; . \"$1\"; echo \"$host_alias $cross_compiling $ac_tool_prefix\""
      Open3.capture2("sh", "-c", script, "sh", environment.fetch("CONFIG_SITE")).first.strip
    end

    assert_equal ["x86_64-linux-gnu yes x86_64-linux-gnu-", "other"], answers
  end

  def test_cmake_and_cargo_build_for_the_platform
    toolchain = File.read(environment.fetch("CMAKE_TOOLCHAIN_FILE"))

    assert_includes toolchain, "set(CMAKE_SYSTEM_NAME Linux)\nset(CMAKE_SYSTEM_PROCESSOR x86_64)\nset(CMAKE_INSTALL_PREFIX /usr/local CACHE PATH \"\")\n"
    assert_includes toolchain, "set(CMAKE_FIND_ROOT_PATH \"#{@ruby}\" \"#{system_files}\" "
    assert_equal "x86_64-unknown-linux-gnu", environment["CARGO_BUILD_TARGET"]
    assert_equal "--target=x86_64-linux-gnu --sysroot=#{system_files}", environment["BINDGEN_EXTRA_CLANG_ARGS_x86_64_unknown_linux_gnu"]
  end

  # A Windows computer starts programs alone. A Makefile of mkmf's there has
  # the runtime's folder of libraries without its drive, and CMake would write
  # Visual Studio's projects.
  def test_on_windows_the_tools_are_programs_and_cmake_writes_msys2s_makefiles
    @computer = Fledge::Platform.find("x64-mingw-ucrt")
    clang = "output = ARGV.index(\"-o\")\nFile.write(ARGV[output + 1], \"\") if output\n"
    @pins = LlvmMingwRelease.write(@folder, @computer, programs: { "clang" => clang, "llvm-ar" => DebianPackage::LLVM_AR })

    assert_equal "MSYS Makefiles", environment["CMAKE_GENERATOR"]
    compiler = File.read(File.join(@dir, "work", "tools", "tools.h"))[/^    \{L"cc", .*$/]
    assert_includes compiler, "L\"#{File.join(@ruby, 'lib').tr('/', '\\').gsub('\\') { '\\\\' }}\""
  end
end
