# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/windows_program"
require "fledge/windows_resources/executable"

# Fledge::WindowsResources::Executable, a program's headers and sections.
class WindowsResourcesExecutableTest < Minitest::Test
  OPTIONAL = WindowsProgram::OPTIONAL
  TABLE = WindowsProgram::TABLE
  ADDED = { [16, 1, 0x409] => "version".b }.freeze

  def test_a_programs_resources_are_read
    assert_equal({ WindowsProgram::MANIFEST => "<assembly/>".b }, executable(WindowsProgram.bytes).resources.leaves)
  end

  # The new resources go in a section after the last one, the old one is
  # renamed where it is, and the headers say where each lies.
  def test_new_resources_go_in_a_section_after_the_last_one
    program = WindowsProgram.bytes
    tree = executable(program).resources.replace(ADDED)
    data = tree.section(0x3000)

    out = executable(program).with_resources(tree)

    assert_equal 3, out.unpack1("v", offset: WindowsProgram::PE + 6)
    assert_equal ".rsrc_o\0".b, out.byteslice(TABLE + 40, 8)
    assert_equal [".rsrc".b.ljust(8, "\0".b), data.bytesize, 0x3000, 0x200, program.bytesize, 0, 0, 0, 0, 0x4000_0040],
      out.byteslice(TABLE + 80, 40).unpack("a8VVVVVVvvV")
    assert_equal [0x4000, 0], [out.unpack1("V", offset: OPTIONAL + 56), out.unpack1("V", offset: OPTIONAL + 64)]
    assert_equal [0x3000, data.bytesize], out.unpack("VV", offset: OPTIONAL + 128)
    assert_equal data.ljust(0x200, "\0".b), out.byteslice((program.bytesize)..)
    assert_equal program.byteslice((WindowsProgram::HEADERS)..), out.byteslice(WindowsProgram::HEADERS...(program.bytesize))
    assert_equal tree.leaves, executable(out).resources.leaves
  end

  # Resources that share their section with other data are read where the
  # data directory says, and the section keeps its name.
  def test_resources_may_start_inside_their_section
    program = WindowsProgram.bytes(at: 16)

    out = executable(program).with_resources(executable(program).resources)

    assert_equal({ WindowsProgram::MANIFEST => "<assembly/>".b }, executable(program).resources.leaves)
    assert_equal ".rsrc\0\0\0".b, out.byteslice(TABLE + 40, 8)
  end

  # A section may take more memory than it has bytes in the file, and the
  # new one goes after all of it.
  def test_the_new_section_goes_after_the_memory_of_the_last_one
    program = patched(TABLE + 40 + 8, [0x1001].pack("V"))

    out = executable(program).with_resources(executable(program).resources)

    assert_equal 0x4000, out.unpack1("V", offset: TABLE + 80 + 12)
  end

  def test_a_program_whose_last_section_is_not_padded_is_padded_first
    program = WindowsProgram.bytes.byteslice(0..-9)
    program[TABLE + 40 + 16, 4] = [0x1f8].pack("V")

    out = executable(program).with_resources(executable(program).resources)

    assert_equal WindowsProgram.bytes.bytesize, out.unpack1("V", offset: TABLE + 80 + 20)
    assert_equal "\0".b * 8, out.byteslice(program.bytesize, 8)
    code = WindowsProgram::HEADERS...(program.bytesize)
    assert_equal program.byteslice(code), out.byteslice(code)
  end

  def test_what_is_not_a_windows_program_is_refused
    assert_refused "program.exe isn't a Windows program, so Fledge can't rewrite it whole", "#!/bin/sh\n".b
    assert_refused "program.exe isn't a Windows program, so Fledge can't rewrite it whole", patched(WindowsProgram::PE, "NE")
    assert_refused "program.exe isn't a 64-bit Windows program, so Fledge can't rewrite it whole", patched(OPTIONAL, [0x10b].pack("v"))
  end

  def test_a_program_cut_short_is_refused
    headers = "program.exe is cut short: its headers end past the file's end, so Fledge can't rewrite it whole"

    assert_refused headers, "MZ".b
    assert_refused headers, WindowsProgram.bytes.byteslice(0, 0x3e)
    assert_refused "program.exe is cut short: its sections end past the file's end, so Fledge can't rewrite it whole", WindowsProgram.bytes.byteslice(0..-2)
  end

  def test_a_signed_program_is_refused
    [[0x800, 16], [0, 16], [0x800, 0]].each do |certificates|
      signed = patched(OPTIONAL + 112 + 32, certificates.pack("VV"))

      assert_refused "program.exe is signed, and Fledge writes a program's icon and version before it is signed, so Fledge can't rewrite it whole", signed
    end
  end

  def test_data_after_the_last_section_is_refused
    assert_refused "program.exe has 3 bytes after its last section, which rewriting it would lose, so Fledge can't rewrite it whole",
      "#{WindowsProgram.bytes}end".b
  end

  def test_headers_with_no_room_for_another_section_are_refused
    full = patched(OPTIONAL + 60, [TABLE + 119].pack("V"))
    room = patched(OPTIONAL + 60, [TABLE + 120].pack("V"))

    assert_refused "program.exe has no room in its headers for another section, so Fledge can't rewrite it whole", full
    assert_instance_of Fledge::WindowsResources::Executable, executable(room)
  end

  def test_a_program_that_lost_its_resources_is_refused
    message = "program.exe has no resources, so it has lost its manifest, so Fledge can't rewrite it whole"

    [patched(OPTIONAL + 128, [0, 0].pack("VV")), patched(OPTIONAL + 108, [2].pack("V")), patched(OPTIONAL + 128, [0x2200].pack("V"))].each do |program|
      error = assert_raises(Fledge::Error) { executable(program).resources }
      assert_equal message, error.message
    end
  end

  # A data directory the header doesn't have is empty, so a program with
  # none for certificates is unsigned.
  def test_a_program_with_fewer_data_directories_is_unsigned
    program = patched(OPTIONAL + 108, [3].pack("V"))
    program[OPTIONAL + 112 + 32, 8] = [1, 1].pack("VV")

    assert_equal 1, executable(program).resources.leaves.size
  end

  private def executable(bytes) = Fledge::WindowsResources::Executable.new(bytes, name: "program.exe")

  private def patched(offset, bytes) = WindowsProgram.bytes.tap { |program| program[offset, bytes.bytesize] = bytes.b }

  private def assert_refused(message, program)
    error = assert_raises(Fledge::Error) { executable(program) }
    assert_equal message, error.message
  end
end
