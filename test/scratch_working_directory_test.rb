# frozen_string_literal: true

require_relative "test_helper"

# What a unit test may write by a relative path: a mutant of lib/ that
# forgets where it was told to write (pym's, in rake misses) must not leave
# files in the checkout (#492).
class ScratchWorkingDirectoryTest < Minitest::Test
  CHECKOUT = File.expand_path("..", __dir__)

  def test_a_test_starts_in_a_folder_that_is_not_the_checkout
    refute_equal File.realpath(CHECKOUT), File.realpath(Dir.pwd)
  end

  def test_a_file_written_by_a_relative_path_stays_out_of_the_checkout
    File.write("written-by-a-test", "")

    assert_path_exists File.join(Dir.pwd, "written-by-a-test")
    refute_path_exists File.join(CHECKOUT, "written-by-a-test")
  ensure
    FileUtils.rm_f(File.join(CHECKOUT, "written-by-a-test"))
  end

  def test_the_folder_is_empty_when_a_test_starts
    assert_empty Dir.children(Dir.pwd)
  end
end
