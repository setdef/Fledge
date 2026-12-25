# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"

# What Fledge::Binary reads from a PE file in Ruby, and how it takes one
# that is damaged or made to mislead. A gem's files are other people's, so
# every offset, count, and name in one may be anything.
class BinaryPeTest < Minitest::Test
  # Where the synthetic program keeps things: its headers, then one
  # section of import data, at RVA and in the file.
  PE = 0x80
  OPTIONAL = PE + 24
  RVA = 0x1000
  RAW = 0x400

  # A DLL whose import table lists +imports+ and whose delay import table
  # lists +delayed+, each imported function by ordinal alone. With +plus+
  # false it is a 32-bit one, and with +addresses+ its delay table gives
  # addresses, as the oldest linkers' did, and not offsets in the image.
  def self.dll(imports: [], delayed: [], plus: true, addresses: false)
    base = 0x1000_0000
    data = "\0".b * 0x400
    names = 0x200
    place = lambda do |name|
      at = names
      data[at, name.bytesize + 1] = "#{name}\0".b
      names += name.bytesize + 1
      RVA + at
    end
    # A lookup table of one entry, by ordinal, and its closing zero.
    ordinal = plus ? [(1 << 63) | 17, 0].pack("Q<Q<") : [(1 << 31) | 17, 0].pack("VV")
    data[0x1c0, ordinal.bytesize] = ordinal
    imports.each_with_index { |name, index| data[index * 20, 20] = [RVA + 0x1c0, 0, 0, place.call(name), RVA + 0x1c0].pack("V5") }
    delayed.each_with_index do |name, index|
      at = place.call(name)
      data[0x100 + (index * 32), 32] = [addresses ? 0 : 1, addresses ? base + at : at, 0, 0, 0, 0, 0, 0].pack("V8")
    end
    optional = plus ? 240 : 224
    out = "\0".b * RAW
    out[0, 2] = "MZ".b
    out[0x3c, 4] = [PE].pack("V")
    out[PE, 24] = ["PE".b, plus ? 0x8664 : 0x14c, 1, 0, 0, 0, optional, 0x2022].pack("a4vvVVVvv")
    out[OPTIONAL, 2] = [plus ? 0x20b : 0x10b].pack("v")
    out[OPTIONAL + (plus ? 24 : 28), plus ? 8 : 4] = [base].pack(plus ? "Q<" : "V")
    out[OPTIONAL + 68, 2] = [3].pack("v")
    out[OPTIONAL + (plus ? 108 : 92), 4] = [16].pack("V")
    directories = OPTIONAL + (plus ? 112 : 96)
    out[directories + 8, 8] = [RVA, (imports.size + 1) * 20].pack("VV") unless imports.empty?
    out[directories + (13 * 8), 8] = [RVA + 0x100, (delayed.size + 1) * 32].pack("VV") unless delayed.empty?
    out[OPTIONAL + optional, 40] = [".idata".b, data.bytesize, RVA, data.bytesize, RAW].pack("a8VVVV").ljust(40, "\0".b)
    out + data
  end

  def dll(**)
    BinaryPeTest.dll(imports: %w[KERNEL32.dll libxml2-16.dll], delayed: %w[USER32.dll], **)
  end

  def read(bytes)
    Fledge::Binary::Pe.binary(bytes, "lib/x.so")
  end

  def refused(bytes)
    assert_raises(Fledge::Error) { read(bytes) }.message
  end

  def patch(bytes, offset, value, format)
    packed = [value].pack(format)
    bytes.dup.tap { |copy| copy[offset, packed.bytesize] = packed }
  end

  def test_the_dlls_of_both_tables_are_read_from_64_and_32_bit_files_that_import_by_ordinal_alone
    [true, false].each do |plus|
      found = read(dll(plus:))

      assert_equal %w[KERNEL32.dll libxml2-16.dll USER32.dll], found.needed, "plus: #{plus}"
      assert_equal [[plus ? "x86_64" : "i386"], 3, :pe], [found.architectures, found.subsystem, found.format]
    end
  end

  def test_a_delay_table_of_addresses_is_read_as_offsets_are
    assert_equal %w[KERNEL32.dll libxml2-16.dll USER32.dll], read(dll(plus: false, addresses: true)).needed
  end

  # A signature follows the last section, which rewriting a program would
  # lose and reading one passes by.
  def test_a_signed_file_is_read
    signed = dll + ("S".b * 64)
    signed = patch(signed, OPTIONAL + 112 + (4 * 8), RAW + 0x400, "V")
    signed = patch(signed, OPTIONAL + 112 + (4 * 8) + 4, 64, "V")

    assert_equal %w[KERNEL32.dll libxml2-16.dll USER32.dll], read(signed).needed
  end

  # A text file that begins with the letters of a program holds no code.
  def test_a_text_that_begins_with_mz_is_no_program
    assert_nil read("MZ is where the notes begin\n")
  end

  def test_a_damaged_file_is_refused_by_name
    bytes = dll
    directories = OPTIONAL + 112
    {
      "cut short in its headers" => bytes.byteslice(0, OPTIONAL + 10),
      "cut short in its tables" => bytes.byteslice(0, RAW + 8),
      "no PE signature" => patch(bytes, PE, 0, "V"),
      "a signature past its end" => patch(bytes, 0x3c, 2 ** 31, "V"),
      "more sections than Windows loads" => patch(bytes, PE + 6, 0xffff, "v"),
      "a table outside every section" => patch(bytes, directories + 8, 0x90_0000, "V"),
      "a name outside every section" => patch(bytes, RAW + 12, 0x90_0000, "V"),
      "a name with no end" => patch(bytes, RAW + 12, RVA + 0x3f0, "V").tap { |copy| copy[RAW + 0x3f0, 16] = "x" * 16 },
      "a table with no end" => bytes.dup.tap { |copy| copy[RAW, 0x400] = ([RVA, 0, 0, RVA, RVA].pack("V5") * 51) + ("\x01".b * 4) },
    }.each do |what, damaged|
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      assert_match(%r{\Alib/x\.so is a damaged PE file: }, refused(damaged), what)
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 10, what
    end
  end

  def test_no_changed_byte_ends_in_anything_but_facts_or_a_message_that_names_the_file
    bytes = dll
    random = Random.new(598)
    3000.times do
      damaged = bytes.dup
      offset = 2 + random.rand(bytes.bytesize - 2)
      damaged.setbyte(offset, random.rand(256))
      begin
        read(damaged)
      rescue Fledge::Error => e
        assert_match(%r{\Alib/x\.so is a damaged PE file: }, e.message, "byte #{offset}")
      end
    end
  end

  def test_the_fixtures_llvm_linked_are_read
    found = read(Binaries.pe(needed: %w[KERNEL32.dll], delayed: %w[USER32.dll]))

    assert_equal %w[KERNEL32.dll USER32.dll], found.needed
  end
end
