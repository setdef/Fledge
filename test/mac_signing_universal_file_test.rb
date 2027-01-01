# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"

# A file of code for several processors, taken apart and put together again.
class MacSigningUniversalFileTest < Minitest::Test
  ARM, INTEL = [nil, "x86_64"].map { |cpu| Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], rpaths: %w[@loader_path/a /opt/b], cpu:) }

  # The processor and subtype of each part, and its alignment. The subtype
  # of the first is marked with a version of pointer authentication, as an
  # arm64e part's is.
  PROCESSORS = [[0x0100000C, 0x81000002, 14], [0x01000007, 3, 12]].freeze

  def setup
    @dir = Dir.mktmpdir
    @path = File.join(@dir, "watch")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def universal(arm, intel)
    second = (16_384 + arm.bytesize).ceildiv(4096) * 4096
    rows = PROCESSORS.zip([[16_384, arm.bytesize], [second, intel.bytesize]]).flat_map { |(*processor, align), place| [*processor, *place, align] }
    [0xCAFEBABE, 2, *rows].pack("N*").ljust(16_384, "\0").+(arm).ljust(second, "\0") + intel
  end

  def test_the_parts_go_back_in_their_order_with_what_the_table_said_of_each
    File.binwrite(@path, universal(ARM, INTEL))

    Fledge::MacSigning::UniversalFile.at(@path).change_parts do |parts|
      assert_equal [ARM, INTEL], parts.map { |path| File.binread(path) }
      assert_equal ["watch"], parts.map { |path| File.basename(path) }.uniq
      File.binwrite(parts.first, "signed" * 1000, mode: "ab")
    end

    assert_equal universal(ARM + ("signed" * 1000), INTEL), File.binread(@path)
  end

  def test_a_table_that_asks_for_gigabytes_between_parts_gets_none
    bytes = universal(ARM, INTEL)
    bytes[24, 4] = [31].pack("N")
    File.binwrite(@path, bytes)

    Fledge::MacSigning::UniversalFile.at(@path).change_parts { nil }

    assert_operator File.size(@path), :<, 1_000_000
  end

  def test_only_a_file_with_parts_is_one
    File.binwrite(@path, ARM)

    assert_nil Fledge::MacSigning::UniversalFile.at(@path)
    assert_nil Fledge::MacSigning::UniversalFile.at(@dir)
  end
end
