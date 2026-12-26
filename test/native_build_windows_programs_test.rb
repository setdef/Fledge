# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/llvm_mingw_release"
require "fledge/native_build/windows_tools"
require "json"

# The tools that Fledge::NativeBuild::WindowsTools gives a gem's build on a
# Windows computer: copies of one program, compiled here by a stand-in that
# writes down how it was run.
class NativeBuildWindowsProgramsTest < Minitest::Test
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
    Fledge::NativeBuild::WindowsPrograms.new(@folder, llvm_mingw:, triple: "aarch64-w64-mingw32").write(dlls: "C:/work/ruby/bin", cmake: nil)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # The names are the ones that WindowsScripts writes, so that a gem's build
  # finds the same on every computer.
  def test_each_tool_is_a_copy_of_the_program
    %w[cc g++ clang++ ar llvm-ranlib windres].each do |name|
      assert_path_exists File.join(@folder, "#{name}.exe")
      assert_path_exists File.join(@folder, "aarch64-w64-mingw32-#{name}.exe") unless name.start_with?("llvm-")
    end
    assert_path_exists File.join(@folder, "aarch64-w64-mingw32-ld.exe")
    refute_path_exists File.join(@folder, "ld.exe")
  end

  def test_the_program_holds_where_llvm_mingw_and_the_apps_dlls_are
    arguments = JSON.parse(File.read(File.join(@folder, "cc.exe")))

    assert_includes arguments, '-DDLLS=L"C:\\\\work\\\\ruby\\\\bin"'
    assert_includes arguments, '-DTRIPLE=L"aarch64-w64-mingw32"'
    assert_equal Fledge::NativeBuild::WindowsPrograms::DRIVER, arguments[-3]
  end
end
