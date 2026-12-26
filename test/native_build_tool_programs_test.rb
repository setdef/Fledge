# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/llvm_mingw_release"
require "fledge/native_build/windows_tools"
require "json"

# The tools that Fledge::NativeBuild::CrossTools gives a gem's build on a
# Windows computer: copies of one program, compiled here by a stand-in that
# writes down how it was run.
class NativeBuildToolProgramsTest < Minitest::Test
  CLANG = <<~RUBY
    require "json"
    output = ARGV.index("-o")
    File.write(ARGV[output + 1], JSON.generate(ARGV)) if output
  RUBY

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @folder = File.join(@dir, "tools")
    FileUtils.mkdir_p(@folder)
    computer = Fledge::Platform.local
    clang = StandInProgram.write(File.join(@dir, "llvm mingw", "bin", computer.executable("clang")), CLANG)
    llvm_mingw = Fledge::LlvmMingw.new(File.dirname(clang, 2), version: "1", computer:)
    @tools = Fledge::NativeBuild::ToolPrograms.new(@folder, triple: "aarch64-linux-musl", llvm_mingw:)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # The rows of the table that the program is compiled with, by their names.
  def table
    File.read(File.join(@folder, "tools.h")).scan(/^    \{L"([^"]+)", (.*)\},$/).to_h
  end

  # The names are the ones that ToolScripts gives, so that a gem's build finds
  # the same on every computer.
  def test_each_tool_is_a_copy_of_the_program_under_every_name
    @tools.compiler(%w[cc gcc], ["C:/llvm/clang.exe"])
    @tools.tool(%w[ar gcc-ar], ["C:/llvm/llvm-ar.exe"])
    @tools.linking_tool("ld", ["C:/llvm/ld.lld.exe"])
    @tools.finish

    names = %w[cc gcc ar gcc-ar].flat_map { |name| [name, "aarch64-linux-musl-#{name}"] } + ["aarch64-linux-musl-ld"]
    assert_equal names.sort, table.keys.sort
    assert_equal names.map { |name| "#{name}.exe" }.sort, Dir.children(@folder).grep(/\.exe\z/).sort - ["driver.exe"]
    assert_equal ["-I", @folder, Fledge::NativeBuild::ToolPrograms::DRIVER], JSON.parse(File.read(File.join(@folder, "cc.exe"))).slice(-5, 3)
  end

  def test_the_table_has_what_each_name_starts
    @tools.compiler(%w[c++], ["C:/llvm mingw/clang++.exe", "--target=aarch64-linux-musl"], libraries: "C:/work/ruby/lib", unwanted: "-Wl,-x")
    @tools.linking_tool("ld", ["C:/llvm/ld.lld.exe", "-m", "aarch64linux"])
    wrapper = @tools.rustc("fledge-rustc", target: "aarch64-unknown-linux-musl", options: %w[-C target-feature=-crt-static])
    @tools.finish

    assert_equal 'COMPILER, L"\"C:\\\\llvm mingw\\\\clang++.exe\" \"--target=aarch64-linux-musl\"", L"C:\\\\work\\\\ruby\\\\lib", L"-Wl,-x"', table.fetch("c++")
    assert_equal 'PLAIN, L"\"C:\\\\llvm\\\\ld.lld.exe\" \"-m\" \"aarch64linux\"", L"", L""', table.fetch("aarch64-linux-musl-ld")
    assert_equal 'RUSTC, L"", L" --target aarch64-unknown-linux-musl ", L" -C target-feature=-crt-static"', table.fetch("fledge-rustc")
    assert_equal File.join(@folder, "fledge-rustc.exe"), wrapper
  end

  # The variables of a build on a Windows computer, which the class +tools+
  # gives for +platform+.
  def windows_environment(tools, platform, **)
    computer = Fledge::Platform.find("x64-mingw-ucrt")
    pins = LlvmMingwRelease.write(File.join(@dir, "release"), computer, programs: { "clang" => CLANG })
    runtimes = Fledge::Runtimes.new(folder: File.join(@dir, "release"), cache_home: File.join(@dir, "cache"))
    tools.new(platform: Fledge::Platform.find(platform), computer:, runtimes:, work: File.join(@dir, "work"), log: StringIO.new, pins:, **)
      .environment(File.join(@dir, "ruby"), ENV.fetch("PATH"))
  end

  # CMake starts no program by a name without its .exe, and a compiler there
  # may be given the build's folder with either separator.
  def test_a_build_on_windows_for_the_other_processor_names_its_compilers_and_its_folder_as_windows_does
    environment = windows_environment(Fledge::NativeBuild::WindowsTools, "aarch64-mingw-ucrt")

    work = File.join(@dir, "work")
    toolchain = File.read(environment.fetch("CMAKE_TOOLCHAIN_FILE"))
    assert_includes toolchain, "set(CMAKE_C_COMPILER \"#{File.join(work, 'tools', 'cc.exe')}\")"
    compiler = File.read(File.join(work, "tools", "tools.h"))[/^    \{L"cc", .*$/]
    [work, work.tr("/", "\\")].each { |path| assert_includes compiler, "-ffile-prefix-map=#{path.gsub('\\') { '\\\\' }}=/build" }
  end
end
