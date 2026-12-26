# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/llvm_mingw_release"
require "fledge/native_build/windows_tools"
require "json"
require "open3"

# The tools that Fledge::NativeBuild::WindowsTools gives a gem's build for
# Windows, with stand-ins for llvm-mingw's that print what they are run
# with. A shell runs each, as a Makefile's recipe does.
class NativeBuildWindowsToolsTest < Minitest::Test
  TRIPLES = { "x64-mingw-ucrt" => "x86_64-w64-mingw32", "aarch64-mingw-ucrt" => "aarch64-w64-mingw32" }.freeze

  # Clang writes its target on a line of its -v, which goes to standard
  # error.
  CLANG = <<~'RUBY'
    require "json"
    abort "clang version 23.1.8\nTarget: x86_64-w64-windows-gnu\nThread model: posix" if ARGV.last == "-v"
    puts JSON.generate([File.basename($0, ".rb"), ARGV])
  RUBY

  PRINT = "require \"json\"\nputs JSON.generate([File.basename($0, \".rb\"), ARGV])\n"

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    # macOS and Linux run scripts. Windows runs the stand-ins of
    # NativeBuildWindowsProgramsTest.
    @computer = Fledge::Platform.find("x86_64-linux")
    programs = TRIPLES.values.flat_map { |triple| ["#{triple}-clang", "#{triple}-clang++"] }.to_h { |name| [name, CLANG] }
    others = TRIPLES.values.product(%w[ar ranlib windres ld]).to_h { |triple, name| ["#{triple}-#{name}", PRINT] }
    @pins = LlvmMingwRelease.write(File.join(@dir, "folder"), @computer, programs: { "clang" => "puts 'clang'", **programs, **others })
    @ruby = File.join(@dir, "target", "ruby")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def tools(name = "x64-mingw-ucrt")
    runtimes = Fledge::Runtimes.new(folder: File.join(@dir, "folder"), cache_home: File.join(@dir, "cache"))
    Fledge::NativeBuild::WindowsTools.new(platform: Fledge::Platform.find(name), computer: @computer, runtimes:, work: File.join(@dir, "work"),
      log: StringIO.new, pins: @pins)
  end

  def environment(name = "x64-mingw-ucrt", path: ENV.fetch("PATH"))
    tools(name).environment(@ruby, path)
  end

  # What the tool +name+ prints, started by a shell that finds it on the
  # build's PATH.
  def run_tool(name, *, env: {}, platform: "x64-mingw-ucrt")
    folder = environment(platform).fetch("PATH").split(File::PATH_SEPARATOR).first
    Open3.capture3(env, "sh", File.join(folder, name), *)
  end

  def compiled_with(...)
    out, err, status = run_tool(...)
    assert_predicate status, :success?, err
    JSON.parse(out)
  end

  # The names that MSYS2's compilers have, and that a configure script given
  # --host looks for.
  def test_each_name_a_build_knows_a_compiler_by_starts_llvm_mingws_for_the_platform
    TRIPLES.each do |platform, triple|
      { "clang" => %w[cc gcc clang], "clang++" => %w[c++ g++ clang++] }.each do |compiler, names|
        [*names, *names.map { |name| "#{triple}-#{name}" }].each do |name|
          program, arguments = compiled_with(name, "-c", "a b.c", platform:)

          assert_equal "#{triple}-#{compiler}", program, name
          assert_includes arguments.each_cons(2), ["-c", "a b.c"]
        end
      end
      assert_equal ["#{triple}-windres", ["in.rc"]], compiled_with("windres", "in.rc", platform:)
      assert_equal ["#{triple}-ar", ["rcD"]], compiled_with("llvm-ar", "rcD", platform:)
    end
  end

  # SQLite's configure refuses the name that Clang gives the target.
  def test_the_compiler_names_its_target_as_gcc_does
    out, = run_tool("cc", "-dumpmachine", platform: "aarch64-mingw-ucrt")
    _, version, = run_tool("cc", "-v")

    assert_equal "aarch64-w64-mingw32\n", out
    assert_equal "clang version 23.1.8\nTarget: x86_64-w64-mingw32\nThread model: posix\n", version
  end

  def test_an_option_of_gccs_linker_that_llvms_lacks_is_left_out
    _, arguments = compiled_with("cc", "a.o", "-Wl,--no-as-needed", "-o", "a.so")

    refute_includes arguments, "-Wl,--no-as-needed"
    assert_includes arguments.each_cons(3), ["a.o", "-o", "a.so"]
  end

  # The build's folder has another name each time.
  def test_a_compiled_file_records_the_same_folder_whatever_the_builds_is
    _, arguments = compiled_with("cc", "-c", "a.c")

    assert_includes arguments, "-ffile-prefix-map=#{File.join(@dir, 'work')}=/build"
  end

  # mini_portile2 names the library it built in LIBRARY_PATH, and a runtime
  # for ARM64 has the C++ library as a DLL, which its app contains.
  def test_a_link_searches_what_the_build_made_and_then_the_apps_dlls
    _, arguments = compiled_with("cc", "a.o", "-Lfirst", env: { "LIBRARY_PATH" => ["ports/sqlite 3/lib", "ports/z/lib"].join(File::PATH_SEPARATOR) })

    assert_equal ["-Lfirst", "-Lports/sqlite 3/lib", "-Lports/z/lib", "-L#{File.join(@ruby, 'bin')}"], arguments.grep(/\A-L/)
  end

  # libtool takes a linker it doesn't know for Microsoft's, and this
  # computer's own compiler finds plain ld on PATH.
  def test_the_linker_has_a_name_of_its_own
    found = environment

    assert_equal %w[x86_64-w64-mingw32-ld x86_64-w64-mingw32-as], found.values_at("LD", "AS")
    folder = found.fetch("PATH").split(File::PATH_SEPARATOR).first
    assert_path_exists File.join(folder, "x86_64-w64-mingw32-ld")
    refute_path_exists File.join(folder, "ld")
  end

  def test_a_program_that_a_build_runs_is_compiled_by_this_computers_compiler
    own = File.join(@dir, "own")
    cc = StandInProgram.write(File.join(own, @computer.executable("cc")), "")

    assert_equal cc, environment(path: own)["CC_FOR_BUILD"]
    refute environment(path: File.join(@dir, "none")).key?("CC_FOR_BUILD")
  end

  # Cargo builds for the platform, and links a crate's build script, which it
  # runs, with this computer's compiler.
  def test_cargo_builds_for_windows_and_links_what_it_runs_for_this_computer
    own = File.join(@dir, "own")
    cc = StandInProgram.write(File.join(own, @computer.executable("cc")), "")

    found = environment("aarch64-mingw-ucrt", path: own)

    assert_equal "aarch64-pc-windows-gnullvm", found["CARGO_BUILD_TARGET"]
    assert_match(/\A--target=aarch64-w64-mingw32 --sysroot=/, found["BINDGEN_EXTRA_CLANG_ARGS_aarch64_pc_windows_gnullvm"])
    assert_equal [cc], found.select { |name, _| name.match?(/\ACARGO_TARGET_\w+_LINKER\z/) }.values
  end

  def test_cmake_builds_for_windows_with_the_same_compilers
    text = File.read(environment("aarch64-mingw-ucrt").fetch("CMAKE_TOOLCHAIN_FILE"))

    assert_includes text, "set(CMAKE_SYSTEM_NAME Windows)\nset(CMAKE_SYSTEM_PROCESSOR ARM64)\n"
    assert_includes text, "set(CMAKE_C_COMPILER \"#{File.join(@dir, 'work', 'tools', 'cc')}\")"
    assert_match(/set\(CMAKE_FIND_ROOT_PATH "#{Regexp.escape(@ruby)}" /, text)
  end

  # A gem that asks CMake for MSYS2's Makefiles on Windows gets this
  # computer's.
  def test_cmake_writes_makefiles_that_this_computers_make_reads
    own = File.join(@dir, "own")
    StandInProgram.write(File.join(own, @computer.executable("cmake")), PRINT)
    environment(path: own)

    out, = Open3.capture3("sh", File.join(@dir, "work", "tools", "cmake"), "..", "-G", "MSYS Makefiles", "-DA=b c")

    assert_equal ["cmake", ["..", "-G", "Unix Makefiles", "-DA=b c"]], JSON.parse(out)
  end

  # ADR 111: whatever a link takes from llvm-mingw is Fledge's choice, so an
  # app that hasn't opted in may hold it.
  def test_what_llvm_mingw_links_into_an_extension_is_under_licenses_any_app_may_hold
    licenses = {
      "compiler-rt, libc++, libc++abi, and libunwind" => "Apache-2.0 WITH LLVM-exception",
      "libc++'s number formatting" => "BSL-1.0",
      "the MinGW-w64 runtime" => "LicenseRef-MinGW-w64-runtime",
      "winpthreads" => "MIT AND BSD-3-Clause",
    }

    assert_equal [:both], licenses.values.map { |license| Fledge::LicensePolicy.ruling(license) }.uniq
  end
end
