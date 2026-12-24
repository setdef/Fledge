# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/stand_in_program"

# What system Fledge::MobileExtensions::BuiltFor takes an Android
# build's shared library for, from what the NDK's llvm-readelf prints,
# which a stand-in prints here.
class MobileBuiltForTest < Minitest::Test
  Target = Data.define(:abi)

  def setup
    @dir = Fledge::LongPath.of(Dir.mktmpdir)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_an_elf_library_without_androids_note_is_linuxs
    assert_equal "Linux x86_64", built_for("ELF Header:", "  Machine:                           Advanced Micro Devices X86-64")
  end

  # A Rakefile that compiles with a Windows computer's own compiler
  # leaves a PE file, whose machine llvm-readelf prints too.
  def test_a_windows_library_is_for_no_android_system
    assert_equal "no Android system", built_for("Format: COFF-x86-64", "  Machine: IMAGE_FILE_MACHINE_AMD64 (0x8664)")
  end

  private def built_for(*lines)
    ndk = Fledge::MobileExtensions::NDK.new(File.join(@dir, "ndk"), host: Fledge::Platform.local)
    StandInProgram.write(ndk.tool("llvm-readelf"), "puts #{lines.join("\n").dump}\n")
    Fledge::MobileExtensions::BuiltFor.new(ndk:).call(Target.new(abi: "arm64-v8a"), File.join(@dir, "libthing.so"))
  end
end
