# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/source_digest"

# What changes the digests of a Ruby file's code (tasks/source_digest.rb):
# an edit inside a method changes that method's alone, an edit outside
# every method, or to which methods there are, changes the outline, and a
# comment changes neither.
class SourceDigestTest < Minitest::Test
  SOURCE = <<~RUBY
    # frozen_string_literal: true

    module Shop
      TAX = 7

      # The total.
      class Cart
        def total(items) = items.sum

        def self.empty
          new
        end

        class << self
          def full = new
        end
      end
    end
  RUBY

  def digest(source = SOURCE) = SourceDigest.new(source)

  def test_each_method_has_a_digest_by_where_coverage_says_it_starts
    assert_equal [[8, 4], [10, 4], [15, 6]], digest.methods.keys
  end

  def test_an_edit_inside_a_method_changes_its_digest_and_no_other
    edited = digest(SOURCE.sub("items.sum", "items.sum * 2"))

    assert_equal digest.outline, edited.outline
    refute_equal digest.methods[[8, 4]], edited.methods[[8, 4]]
    assert_equal digest.methods.values.drop(1), edited.methods.values.drop(1)
  end

  def test_an_edit_outside_every_method_changes_the_outline
    refute_equal digest.outline, digest(SOURCE.sub("TAX = 7", "TAX = 8")).outline
  end

  # A method added can override one a test ran, or be a test that no run
  # has seen, without an edit to any method a test ran.
  def test_a_method_added_changes_the_outline_and_leaves_the_other_methods
    added = digest(SOURCE.sub("    def self.empty", "    def count = 0\n\n    def self.empty"))

    refute_equal digest.outline, added.outline
    assert_empty digest.methods.values - added.methods.values
    assert_equal 4, added.methods.size
  end

  def test_a_method_renamed_or_removed_changes_the_outline
    refute_equal digest.outline, digest(SOURCE.sub("def full", "def whole")).outline
    refute_equal digest.outline, digest(SOURCE.sub("    def total(items) = items.sum\n", "")).outline
  end

  def test_comments_and_blank_lines_change_nothing
    commented = digest(SOURCE.gsub("# The total.", "# What the cart costs.\n\n").sub("items.sum", "items.sum # all of them"))

    assert_equal [digest.outline, digest.methods.values], [commented.outline, commented.methods.values]
  end

  def test_a_magic_comment_changes_the_outline
    refute_equal digest.outline, digest(SOURCE.sub("true", "false")).outline
  end

  def test_the_same_method_in_another_class_has_another_digest
    twins = digest("class A\n  def to_s = 'x'\nend\nclass B\n  def to_s = 'x'\nend\n")

    assert_equal 2, twins.methods.values.uniq.size
  end
end
