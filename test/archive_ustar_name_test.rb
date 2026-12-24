# frozen_string_literal: true

require_relative "test_helper"

# Where a ustar header puts a path, at each of its two fields' limits.
class ArchiveUstarNameTest < Minitest::Test
  def split(path) = Fledge::Archive::UstarName.split(path)

  def test_a_path_of_100_bytes_is_the_name_alone
    assert_equal ["a/#{'b' * 98}", ""], split("a/#{'b' * 98}")
  end

  def test_a_longer_one_has_its_folders_in_the_prefix
    assert_equal ["b" * 100, "a"], split("a/#{'b' * 100}")
    assert_equal ["n" * 100, "a" * 155], split("#{'a' * 155}/#{'n' * 100}")
  end

  def test_a_path_neither_field_can_hold_has_neither
    assert_nil split("#{'a' * 156}/#{'n' * 100}")
    assert_nil split("a/#{'n' * 101}")
    assert_nil split("n" * 101)
  end

  # A folder's path ends with a slash, which must not leave the name empty.
  def test_a_long_folders_name_is_not_split_at_its_last_slash
    assert_nil split("#{'a' * 120}/")
  end
end
