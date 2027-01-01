# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/allocation_bound"
require "macho"

# What Fledge::Binary reads from a Mach-O file, the same on every computer,
# and how it takes one that is damaged or made to mislead. A gem's files
# are other people's, so every offset and count in one may be anything.
class BinaryMachoTest < Minitest::Test
  include AllocationBound

  LIBSYSTEM = "/usr/lib/libSystem.B.dylib"
  LIBXML2 = "/usr/local/opt/libxml2/lib/libxml2.2.dylib"

  # A dylib, or for another processor a bundle.
  def library(cpu: nil, needed: [LIBSYSTEM])
    Binaries.macho(needed:, install_name: (cpu ? nil : "@rpath/libraylib.600.dylib"), cpu:)
  end

  def intel
    library(cpu: "x86_64", needed: [LIBSYSTEM, LIBXML2])
  end

  def read(bytes)
    Fledge::Binary::Macho.binary(bytes, "lib/x.bundle")
  end

  def refused(bytes)
    error = assert_raises(Fledge::Error) { read(bytes) }
    assert_match(%r{\Alib/x\.bundle is a damaged Mach-O file: }, error.message)
    error.message
  end

  # A universal file of +thins+, as lipo joins them.
  def universal(*thins)
    MachO::FatFile.new_from_machos(*thins.map { |bytes| MachO::MachOFile.new_from_bin(bytes.dup) }).serialize
  end

  # +bytes+ with +value+ packed as +format+ written at +offset+.
  def patch(bytes, offset, value, format)
    packed = [value].pack(format)
    bytes.dup.tap { |copy| copy[offset, packed.bytesize] = packed }
  end

  def test_the_run_paths_are_read_in_order
    assert_equal ["@loader_path/a", "/opt/b"], read(Binaries.macho(needed: [LIBSYSTEM], rpaths: %w[@loader_path/a /opt/b])).rpaths
  end

  def test_a_universal_file_is_read_by_the_part_for_the_apps_processor_and_holds_code_for_each
    binary = read(universal(intel, library))

    assert_equal [LIBSYSTEM], binary.needed
    assert_equal %w[aarch64 x86_64], binary.architectures.sort
  end

  def test_a_universal_file_with_no_part_for_the_apps_processor_is_read_by_its_parts
    binary = read(universal(intel))

    assert_equal [LIBSYSTEM, LIBXML2], binary.needed
    assert_equal %w[x86_64], binary.architectures
  end

  # A table can list a processor no name is known for, and a part for a
  # PowerPC is big-endian.
  def test_every_processor_a_universal_file_lists_is_named
    powerpc = [0xFEEDFACE, 18, 0, 6, 0, 0, 0].pack("N7")
    table = [0xCAFEBABE, 2, 18, 0, 64, powerpc.bytesize, 0, 99, 0, 96, powerpc.bytesize, 0].pack("N12")

    binary = read(table.ljust(64, "\0") + powerpc.ljust(32, "\0") + powerpc)

    assert_equal ["ppc", "cputype 99"], binary.architectures
  end

  # lipo joins static libraries too, which are code that links nothing.
  def test_a_universal_static_library_is_an_archive
    table = [0xCAFEBABE, 1, 0x0100000C, 0, 32, 8, 3].pack("N7")

    binary = read("#{table}\0\0\0\0!<arch>\n".b)

    assert_equal [:archive, []], [binary.format, binary.needed]
  end

  # A linker newer than the reader writes commands it doesn't know, which
  # say nothing that Fledge reads.
  def test_a_load_command_of_a_newer_linker_is_passed_over
    bytes = library
    start = 32
    bytes.unpack1("V", offset: 16).times do
      break if bytes.unpack1("V", offset: start) == 0x1b

      start += bytes.unpack1("V", offset: start + 4)
    end
    assert_equal 0x1b, bytes.unpack1("V", offset: start), "the premise: the file has an LC_UUID"

    assert_equal read(bytes), read(patch(bytes, start, 0x7fff, "V"))
  end

  def test_the_oldest_ios_is_read_apart_from_the_oldest_macos
    bytes = Binaries.macho(minos: "17.0", platform: "ios")

    assert_equal "17.0", Fledge::Binary::Macho.ios_minimum(bytes, "lib/x.bundle")
    assert_nil Fledge::Binary::Macho.ios_minimum(library, "lib/x.bundle")
    assert_nil read(bytes).macos_minimum
  end

  # dyld loads a file only into a process for a system the file says it was
  # built for, which an older deployment target has the linker say in
  # another command.
  def test_the_systems_a_file_was_built_for_are_read_from_either_command
    bytes = library
    start = 32
    start += bytes.unpack1("V", offset: start + 4) until bytes.unpack1("V", offset: start) == 0x32

    assert_equal ["darwin"], read(bytes).systems
    assert_equal ["ios"], read(Binaries.macho(minos: "17.0", platform: "ios")).systems
    assert_equal ["platform 11"], read(patch(bytes, start + 8, 11, "V")).systems
    assert_equal ["ios"], read(patch(bytes, start, 0x25, "V")).systems
    assert_empty read(patch(bytes, start, 0x7fff, "V")).systems
  end

  def test_a_file_cut_short_anywhere_is_refused_by_name_or_read_whole
    bytes = library
    whole = read(bytes)

    4.step(bytes.bytesize - 1, 7) do |length|
      read(bytes.byteslice(0, length)).then { |found| assert_equal whole, found, "cut to #{length} bytes" }
    rescue Fledge::Error => e
      assert_match(%r{\Alib/x\.bundle is a damaged Mach-O file: }, e.message, "cut to #{length} bytes")
    end
    refused(bytes.byteslice(0, 40))
  end

  # A count the file can't hold would have a reader allocate or loop for as
  # long as it says.
  def test_a_count_the_file_cannot_hold_is_refused_at_once
    read(library)
    many = 1 << 20
    {
      "load commands" => [0xFEEDFACF, 0x0100000C, 0, 6, many, 8 * many, 0, 0].pack("V8") + ([0x7fff, 8].pack("V2") * many),
      "size of load commands" => patch(library, 20, 2 ** 31, "V"),
      "a part past the end" => [0xCAFEBABE, 1, 0x0100000C, 0, 4096, 2 ** 31, 12].pack("N7"),
      "one part listed many times" => ([0xCAFEBABE, 40].pack("N2") + ([0x0100000C, 0, 1024, library.bytesize, 0].pack("N5") * 40)).ljust(1024, "\0") + library,
    }.each do |what, damaged|
      assert_allocates_at_most(100_000, what) { refused(damaged.b) }
    end
  end

  # Whatever a byte is changed to, the read ends, with the facts or with an
  # error that names the file.
  def test_no_changed_byte_ends_in_anything_but_facts_or_a_message_that_names_the_file
    random = Random.new(598)
    [library, universal(library, intel)].each do |bytes|
      read(bytes)
      1500.times do
        damaged = bytes.dup
        offset = 4 + random.rand([bytes.bytesize, 4096].min - 4)
        damaged.setbyte(offset, random.rand(256))
        assert_allocates_at_most(100_000, "byte #{offset}") do
          read(damaged)
        rescue Fledge::Error => e
          assert_match(%r{\Alib/x\.bundle is a damaged Mach-O file: }, e.message, "byte #{offset}")
        end
      end
    end
  end

  # A build reads the files it has in memory, and a damaged one ends it.
  def test_binary_reads_a_mach_o_file_with_no_tool_and_refuses_a_damaged_one
    assert_equal [LIBSYSTEM], Fledge::Binary.parse({ "x.bundle" => library }).fetch("x.bundle").needed

    error = assert_raises(Fledge::Error) { Fledge::Binary.parse({ "lib/x.bundle" => library.byteslice(0, 40) }) }
    assert_includes error.message, "lib/x.bundle is a damaged Mach-O file"
  end
end
