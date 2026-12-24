# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"

# What Fledge::Binary reads from an ELF file in Ruby, and how it takes one
# that is damaged or made to mislead. A gem's files are other people's, so
# every offset and count in one may be anything.
class BinaryElfTest < Minitest::Test
  # A file with every fact Binary takes of an ELF file.
  def library
    Binaries.elf(needed: %w[libc.so.6], versions: %w[GLIBC_2.2.5 GLIBC_2.34 GLIBC_2.17])
  end

  def read(bytes)
    Fledge::Binary::Elf.binary(bytes, "lib/x.so")
  end

  def refused(bytes)
    assert_raises(Fledge::Error) { read(bytes) }.message
  end

  # +bytes+ with +value+ packed as +format+ written at +offset+.
  def patch(bytes, offset, value, format)
    packed = [value].pack(format)
    bytes.dup.tap { |copy| copy[offset, packed.bytesize] = packed }
  end

  # The offset of the program header of +type+, and of the dynamic
  # entry of +tag+, in a 64-bit little-endian file.
  def segment(bytes, type)
    table = bytes.unpack1("Q<", offset: 32)
    count = bytes.unpack1("v", offset: 56)
    Array.new(count) { |index| table + (index * 56) }.find { |at| bytes.unpack1("V", offset: at) == type }
  end

  def dynamic_entry(bytes, tag)
    start = bytes.unpack1("Q<", offset: segment(bytes, 2) + 8)
    (start..).step(16).find { |at| [tag, 0].include?(bytes.unpack1("Q<", offset: at)) }
  end

  def test_the_newest_version_of_each_family_is_kept_by_number_not_by_text
    names = %w[CXXABI_1.3.9 GLIBCXX_3.4.29 GLIBCXX_3.4.21 GLIBC_2.4 GLIBC_2.14 GLIBC_2.2.5]

    assert_equal({ "CXXABI" => "1.3.9", "GLIBCXX" => "3.4.29", "GLIBC" => "2.14" }, Fledge::Binary::Elf.newest(names))
  end

  def test_a_name_with_no_dotted_number_is_not_a_version
    assert_equal({ "GLIBCXX" => "3.4" }, Fledge::Binary::Elf.newest(%w[CXXABI_TM_1 GLIBCXX_3.4]))
  end

  def test_an_older_rpath_is_read_where_a_file_has_no_runpath
    bytes = Binaries.elf(needed: %w[libc.so.6], rpath: "/opt/xml/lib:$ORIGIN/../lib")

    assert_equal ["/opt/xml/lib", "$ORIGIN/../lib"], read(bytes).rpaths
  end

  def test_a_file_cut_short_anywhere_is_refused_by_name_or_read_whole
    bytes = library
    whole = read(bytes)

    4.step(bytes.bytesize - 1, 17) do |length|
      read(bytes.byteslice(0, length)).then { |found| assert_equal whole, found, "cut to #{length} bytes" }
    rescue Fledge::Error => e
      assert_match(%r{\Alib/x\.so is a damaged ELF file: }, e.message, "cut to #{length} bytes")
    end
    assert_match(%r{\Alib/x\.so is a damaged ELF file: }, refused(bytes.byteslice(0, bytes.bytesize / 2)))
  end

  def test_a_file_that_only_begins_as_an_elf_file_does_is_refused
    assert_match(%r{\Alib/x\.so is a damaged ELF file: }, refused("\x7FELF not one".b))
    assert_match(%r{\Alib/x\.so is a damaged ELF file: }, refused("\x7FELF".b))
  end

  # A count the file can't hold would have a reader allocate or loop for as
  # long as it says.
  def test_a_count_the_file_cannot_hold_is_refused_at_once
    bytes = library
    {
      "program headers" => patch(bytes, 56, 0xfffe, "v"),
      "version requirements" => patch(bytes, dynamic_entry(bytes, 0x6fffffff) + 8, 2 ** 62, "Q<"),
    }.each do |what, damaged|
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      assert_includes refused(damaged), "damaged ELF file", what
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 10, what
    end
  end

  def test_an_address_no_segment_holds_is_refused_not_read_as_nothing
    bytes = library

    [5, 0x6ffffffe].each do |tag|
      assert_includes refused(patch(bytes, dynamic_entry(bytes, tag) + 8, 2 ** 40, "Q<")), "damaged ELF file", "tag #{tag}"
    end
  end

  def test_a_name_past_the_end_of_the_file_is_refused
    bytes = library

    assert_includes refused(patch(bytes, dynamic_entry(bytes, 1) + 8, 2 ** 32, "Q<")), "damaged ELF file"
  end

  # Whatever a byte is changed to, the read ends, with the facts or with an
  # error that names the file.
  def test_no_changed_byte_ends_in_anything_but_facts_or_a_message_that_names_the_file
    bytes = library
    random = Random.new(598)
    slowest = 0.0
    1500.times do
      damaged = bytes.dup
      offset = 4 + random.rand([bytes.bytesize, 4096].min - 4)
      damaged.setbyte(offset, random.rand(256))
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      begin
        read(damaged)
      rescue Fledge::Error => e
        assert_match(%r{\Alib/x\.so is a damaged ELF file: }, e.message, "byte #{offset}")
      end
      slowest = [slowest, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started].max
    end

    assert_operator slowest, :<, 10
  end
end
