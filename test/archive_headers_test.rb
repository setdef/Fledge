# frozen_string_literal: true

require_relative "test_helper"
require "rubygems/package"
require "stringio"
require "zlib"

# The entries Fledge::Archive::Headers reads of a .tar.gz, from tars
# written here block by block, in each way GNU tar, bsdtar, and Fledge
# say what a ustar header has no room for.
class ArchiveHeadersTest < Minitest::Test
  LONG = "top/#{'d' * 90}/#{'n' * 90}"

  def setup
    @dir = Dir.mktmpdir
    @path = File.join(@dir, "a.tar.gz")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # One tar entry: its header, of +type+, and +data+ padded to blocks.
  def block(name, type: "0", data: "", mode: 0o644, linkname: "")
    header = Gem::Package::TarHeader.new(name: name.b, prefix: "".b, mode:, size: data.bytesize, typeflag: type, linkname: linkname.b,
      uname: "", gname: "")
    header.to_s + data.b + ("\0".b * (-data.bytesize % 512))
  end

  def record(key, value)
    body = " #{key}=#{value}\n".b
    length = body.bytesize
    length += 1 until length.to_s.bytesize + body.bytesize == length
    length.to_s.b + body
  end

  def read(*blocks)
    Zlib::GzipWriter.open(@path) { |gzip| gzip.write(blocks.join + ("\0" * 1024)) }
    Fledge::Archive::Headers.read(@path).map { |entry| [entry.path, entry.type, entry.mode, entry.link] }
  end

  def test_each_entry_has_its_name_type_mode_and_link_target
    found = read(block("top/", type: "5", mode: 0o755), block("top/run", mode: 0o755, data: "x"), block("top/read"),
      block("top/link", type: "2", mode: 0o777, linkname: "run"))

    assert_equal [
      ["top", :directory, 0o755, ""],
      ["top/run", :file, 0o755, ""],
      ["top/read", :file, 0o644, ""],
      ["top/link", :symlink, 0o777, "run"],
], found
  end

  def test_gnu_tars_long_name_and_long_link_entries_name_the_entry_after_them
    found = read(block("././@LongLink", type: "L", data: "#{LONG}\0"), block("././@LongLink", type: "K", data: "#{'t' * 120}\0"),
      block("cut", type: "2", linkname: "cut"), block("top/next"))

    assert_equal [[LONG, "t" * 120], ["top/next", ""]], found.map { |path, _, _, link| [path, link] }
  end

  def test_a_pax_header_names_the_entry_after_it_and_a_global_one_every_entry_after_it
    found = read(block("g", type: "g", data: record("linkpath", "everywhere")),
      block("x", type: "x", data: record("path", "top/ü") + record("mtime", "1.5")), block("cut", type: "2"),
      block("top/next", type: "2", linkname: "cut"))

    assert_equal [["top/ü", "everywhere"], ["top/next", "everywhere"]], found.map { |path, _, _, link| [path, link] }
    assert_equal Encoding::UTF_8, found.first.first.encoding
  end

  def test_a_pax_header_of_its_own_wins_over_the_global_one
    found = read(block("g", type: "g", data: record("path", "top/global")), block("x", type: "x", data: record("path", "top/own")), block("cut"))

    assert_equal ["top/own"], found.map(&:first)
  end

  # The folder an archive was packed in, and the "./" before a name, are
  # no part of the names.
  def test_the_folder_it_was_packed_in_is_left_out_of_the_names
    found = read(block("./", type: "5"), block(".", type: "5"), block("./top/old", type: "\0"))

    assert_equal [["top/old", :file]], found.map { |path, type| [path, type] }
  end

  def test_a_pax_records_value_may_hold_spaces_and_equals_signs
    found = read(block("x", type: "x", data: record("path", "top/a b=c")), block("cut"))

    assert_equal ["top/a b=c"], found.map(&:first)
  end

  def test_an_entry_of_a_type_it_does_not_know_stops_it
    error = assert_raises(Fledge::Error) { read(block("top/hard", type: "1", linkname: "top/run")) }

    assert_equal "#{@path} holds top/hard as a tar entry of type \"1\", which fledge does not read", error.message
  end

  # A size of 8 GiB or more is the one thing a pax header says that would
  # move where the next header is.
  def test_a_pax_header_that_says_an_entrys_size_stops_it
    error = assert_raises(Fledge::Error) { read(block("x", type: "x", data: record("size", "3")), block("top/a")) }

    assert_equal "#{@path} says an entry's size in a pax header, which fledge does not read", error.message
  end

  # A record starts with the digits of its length and ends with its
  # newline, both counted.
  def test_a_damaged_pax_header_stops_it
    ["no length\n", "99 path=short\n", "0 \n", "9 path=ab", "8 path \n", "+12 path=ab\n", "11 path=a\nX"].each do |data|
      error = assert_raises(Fledge::Error) { read(block("x", type: "x", data:), block("top/a")) }

      assert_equal "#{@path} holds a damaged pax header", error.message
    end
  end

  # An archive is input from outside, so its names and link targets pass
  # Fledge::Entry's check.
  def test_a_name_or_a_link_target_that_could_leave_the_app_stops_it
    [block("../out"), block("/out")].each { |bad| assert_raises(Fledge::Error) { read(bad) } }
    ["../../out", "/etc"].each do |target|
      error = assert_raises(Fledge::Error) { read(block("top/link", type: "2", linkname: target)) }

      assert_equal "#{@path} holds a symbolic link to #{target.inspect}, which is not a safe path for a link in an app", error.message
    end
  end

  def test_a_file_that_is_no_tar_gz_stops_it
    File.binwrite(@path, "not an archive")

    error = assert_raises(Fledge::Error) { Fledge::Archive::Headers.read(@path) }

    assert_match(/\Afledge can't read #{Regexp.escape(@path)}: /, error.message)
  end
end
