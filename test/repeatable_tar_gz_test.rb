# frozen_string_literal: true

require_relative "test_helper"

# The archives Fledge::RepeatableTarGz writes: npm's packages, and
# what fledge vendor keeps of a compiled gem.
class RepeatableTarGzTest < Minitest::Test
  File = Struct.new(:path, :mode, :read)

  # The header and bytes of each entry of an archive of files at +paths+,
  # by its whole name, and the archive's bytes.
  def written(*paths)
    Dir.mktmpdir do |dir|
      path = "#{dir}/held.tgz"
      Fledge::RepeatableTarGz.new(path, kind: "a test").write(paths.map { |name| File.new(name, 0o755, "in #{name}") })
      bytes = ::File.binread(path)
      found = {}
      Gem::Package::TarReader.new(StringIO.new(Zlib.gunzip(bytes))) { |tar| tar.each { |entry| found[entry.full_name] = [entry.header, entry.read] } }
      [found, bytes]
    end
  end

  def test_an_archive_holds_each_files_bytes_and_mode
    found, = written("a", "b/c")

    assert_equal({ "a" => [0o755, "in a"], "b/c" => [0o755, "in b/c"] }, found.transform_values { |header, bytes| [header.mode, bytes] })
  end

  def test_a_tar_header_holds_100_bytes_of_name_and_155_of_folders_before_it
    whole = "a/#{'b' * 98}"
    split = "#{'d' * 155}/f"

    found, = written(whole, split)

    assert_equal [["", whole], ["d" * 155, "f"]], found.values.map { |header, _| [header.prefix, header.name] }
    error = assert_raises(Fledge::Error) { written("#{'d' * 156}/f") }
    assert_includes error.message, "is too long a path for a test, which holds 100 bytes"
  end

  # The time npm pack records, no system, and the two empty blocks that end
  # a tar.
  def test_an_archive_records_one_time_and_no_system_and_ends_as_a_tar_ends
    found, bytes = written("a")
    tar = Zlib.gunzip(bytes)

    assert_equal [499_162_500, 499_162_500, 255], [found.fetch("a").first.mtime, bytes[4, 4].unpack1("V"), bytes.getbyte(9)]
    assert_equal [0, "\0".b * 1024], [tar.bytesize % 512, tar.byteslice(-1024, 1024)]
  end
end
