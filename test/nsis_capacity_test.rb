# frozen_string_literal: true

require_relative "test_helper"

# Fledge::Nsis::Capacity: whether an app's files fit in a setup program,
# judged by a capacity of a few bytes, so that no test writes a large file.
class NsisCapacityTest < Minitest::Test
  def setup
    @folder = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@folder)
  end

  # Why the +files+, contents by path, don't fit in +most+ bytes.
  def excess(files, most:)
    files.each { |path, content| Fledge::Entry.file(path, content).write_into(@folder) }
    Fledge::Nsis::Capacity.new(most:).excess(Fledge::Nsis::Contents.new(@folder))
  end

  def test_files_that_fill_it_fit
    assert_nil excess({ "app/a" => "aaaa", "b" => "bbbbbb" }, most: 10)
  end

  def test_an_app_with_no_file_fits
    assert_nil excess({}, most: 0)
  end

  def test_one_file_too_large_by_itself_is_named
    assert_equal "app/movie.bin alone has 1,234", excess({ "app/movie.bin" => "m" * 1234, "b" => "b" }, most: 1233)
  end

  def test_files_too_large_together_are_counted
    assert_equal "the app's files have 1,200 together", excess({ "a" => "a" * 700, "b" => "b" * 500 }, most: 1199)
  end

  # makensis keeps one copy of files with the same contents.
  def test_files_with_the_same_contents_count_once
    files = { "a" => "a" * 6, "app/copy" => "a" * 6, "other" => "b" * 6 }

    assert_nil excess(files, most: 12)
    assert_equal "the app's files have 12 together", excess(files, most: 11)
  end

  # NSIS counts in signed 32-bit numbers, and what it adds to the files has
  # to fit as well.
  def test_what_nsis_adds_to_the_files_has_room
    assert_equal 2_100_000_000, Fledge::Nsis::Capacity::MOST
    assert_operator Fledge::Nsis::Capacity::MOST, :<, 2 ** 31
  end
end
