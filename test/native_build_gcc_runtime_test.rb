# frozen_string_literal: true

require_relative "test_helper"

# Where a gem's build on Windows finds GCC's C++ runtime as static
# libraries. The MSYS2 is a folder made here, so these run on any computer.
class NativeBuildGccRuntimeTest < Minitest::Test
  GCC_RUNTIME = Fledge::NativeBuild::GccRuntime

  # The libraries copied for +platform+ from an MSYS2 whose environments
  # each have +names+.
  def copied(platform, names)
    Dir.mktmpdir do |dir|
      %w[ucrt64 clangarm64].each do |environment|
        FileUtils.mkdir_p(File.join(dir, environment, "lib"))
        names.each { |name| File.write(File.join(dir, environment, "lib", name), environment) }
      end
      lib = File.join(dir, "ruby", "lib")
      FileUtils.mkdir_p(lib)
      GCC_RUNTIME.copy(dir, platform:, lib:)
      Dir.children(lib).sort.to_h { |name| [name, File.read(File.join(lib, name))] }
    end
  end

  # The linker takes libstdc++.a where a folder has no libstdc++.dll.a, so
  # the import library beside it in the MSYS2 stays there.
  def test_x64_windows_gets_the_static_libraries_of_gccs_cxx_runtime_and_no_import_library
    assert_equal %w[libpthread.a libstdc++.a libwinpthread.a].to_h { |name| [name, "ucrt64"] },
      copied("x64-mingw-ucrt", %w[libpthread.a libstdc++.a libstdc++.dll.a libwinpthread.a libwinpthread.dll.a])
  end

  # The runtimes of ARM64 Windows hold LLVM's C++ runtime as DLLs.
  def test_arm64_windows_gets_none
    assert_empty copied("aarch64-mingw-ucrt", %w[libc++.a libwinpthread.a])
  end

  # An MSYS2 without its C++ compiler has no libstdc++, and a C extension
  # compiles without it.
  def test_a_library_the_msys2_lacks_is_left_out
    assert_equal({ "libwinpthread.a" => "ucrt64" }, copied("x64-mingw-ucrt", %w[libwinpthread.a]))
  end

  # On musl Linux the library comes from the compiler, which names its
  # static libstdc++, or prints the bare name when it has none, as a gcc
  # without g++ does, or can't run at all.
  def test_musl_linux_gets_the_static_libstdcxx_its_compiler_names
    Dir.mktmpdir do |dir|
      static = File.join(dir, "gcc", "libstdc++.a")
      FileUtils.mkdir_p(File.dirname(static))
      File.write(static, "archive")
      lib = File.join(dir, "lib")
      FileUtils.mkdir_p(lib)
      compiler = lambda do |answer|
        [RbConfig.ruby, "-e", "warn 'gcc: note'; print #{answer.inspect} if ARGV == ['-print-file-name=libstdc++.a']", "--"]
      end

      # The bare name is no path, even where a file of that name is in the
      # folder the build runs in.
      File.write(File.join(dir, "libstdc++.a"), "not the compiler's")
      Dir.chdir(dir) { GCC_RUNTIME.copy_compilers(compiler.call("libstdc++.a"), lib:) }
      assert_nil GCC_RUNTIME.copy_compilers([File.join(dir, "no-such-compiler")], lib:)
      assert_empty Dir.children(lib)

      out, err = capture_subprocess_io { GCC_RUNTIME.copy_compilers(compiler.call("#{static}\n"), lib:) }
      assert_equal({ "libstdc++.a" => "archive" }, Dir.children(lib).to_h { |name| [name, File.read(File.join(lib, name))] })
      assert_equal ["", ""], [out, err], "what the compiler says on its standard error stays out of the build's"
    end
  end

  # The runtime's Ruby runs the script with no file of Fledge's beside it.
  def test_the_builds_script_holds_the_module_it_calls
    assert_includes Fledge::NativeBuild::SCRIPT, File.read(Fledge::NativeBuild::GCC_RUNTIME)
  end
end
