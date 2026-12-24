# frozen_string_literal: true

require_relative "test_helper"
require "rubygems/package"
require "zlib"

# The blocks Fledge::Archive::TarGzWriter writes, header by header, which
# ArchiveWriterTest reads back as entries.
class ArchiveTarGzWriterTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    @path = File.join(@dir, "a.tar.gz")
    @source = File.join(@dir, "source")
    File.binwrite(@source, "abc")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def member(name, type: :file, mode: 0o644, link: "", size: (type == :file) ? 3 : 0)
    Fledge::Archive::Members::Member.new(name:, type:, mode:, link:, source: @source, size:, time: 1_000_000)
  end

  def write(*members)
    Fledge::Archive::TarGzWriter.new(@path).write(members)
  end

  def headers(*members)
    write(*members)
    Zlib::GzipReader.open(@path) { |gzip| Gem::Package::TarReader.new(gzip).map(&:header) }
  end

  def test_each_header_says_the_members_type_mode_time_and_size
    found = headers(member("d", type: :directory, mode: 0o755), member("d/f", mode: 0o600), member("d/l", type: :symlink, mode: 0o777, link: "f"))

    assert_equal [["d/", "5", 0o755, 0, ""], ["d/f", "0", 0o600, 3, ""], ["d/l", "2", 0o777, 0, "f"]],
      found.map { |header| [header.name, header.typeflag, header.mode, header.size, header.linkname] }
    assert_equal [1_000_000] * 3, found.map(&:mtime)
  end

  def test_the_archive_ends_with_two_blocks_of_zeros
    write(member("f"))

    tar = Zlib::GzipReader.open(@path, &:read)

    assert_equal 512 * 4, tar.bytesize
    assert_equal "\0".b * 1024, tar.byteslice(-1024, 1024)
  end

  # A pax header comes first only for what a ustar header can't say, and
  # that header keeps the first 100 bytes of the name.
  def test_a_name_too_long_for_a_ustar_header_has_a_pax_header_before_it
    pax, header = headers(member("m#{'n' * 119}"))

    assert_equal ["x", "PaxHeader/m#{'n' * 89}", "", 0o644, "", "", 1_000_000],
      [pax.typeflag, pax.name, pax.prefix, pax.mode, pax.uname, pax.gname, pax.mtime]
    assert_equal ["m#{'n' * 99}", ""], [header.name, header.prefix]
  end

  def test_a_link_target_of_100_bytes_needs_no_pax_header_and_a_longer_one_does
    short = headers(member("l", type: :symlink, link: "t" * 100))
    long = headers(member("l", type: :symlink, link: "t" * 101))

    assert_equal [["2", "t" * 100]], short.map { |header| [header.typeflag, header.linkname] }
    assert_equal ["x", "2"], long.map(&:typeflag)
  end

  # A record's length counts its own digits, which here makes it one
  # digit longer.
  def test_a_pax_record_counts_the_digit_its_length_gains
    name = "é#{'a' * 90}"

    write(member(name))

    assert_equal [name], Fledge::Archive::Headers.read(@path).map(&:path)
    assert_includes Zlib::GzipReader.open(@path, &:read).b, "102 path=".b
  end

  def test_a_file_of_8_gib_or_more_is_refused
    error = assert_raises(Fledge::Error) { write(member("f", size: 8 ** 11)) }

    assert_equal "#{@source} is too large for a .tar.gz, whose files are under 8 GiB", error.message
  end

  def test_a_file_that_is_not_the_size_it_was_stops_it
    [4, (8 ** 11) - 1].each do |size|
      error = assert_raises(Fledge::Error) { write(member("f", size:)) }

      assert_equal "#{@source} changed while the archive was written", error.message
    end
  end
end
