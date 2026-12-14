# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/mutation"

# The comments that turn a change off, beside the code (Stryker (for
# Ruby)'s disable comments), and the reason each one gives
# (tasks/mutation/comments.rb).
class MutationCommentsTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def test_a_comment_that_turns_a_change_off_gives_its_reason_after_a_colon
    source = <<~RUBY
      # Stryker disable next-line EqualityOperator: at 100 both branches give 10
      a >= 100
      # Stryker disable all: generated from the rate table
      RATES = {}
      # Stryker restore all
    RUBY

    assert_empty Mutation::Comments.without_reason(source)
  end

  def test_a_comment_with_no_reason_is_named_by_its_line
    source = <<~RUBY
      a = 1
      # Stryker disable next-line EqualityOperator
      a >= 100
      #Stryker disable StringLiteral:
      b = "x"
      # Stryker disable next-line all:    
      c = 2
    RUBY

    assert_equal [2, 4, 6], Mutation::Comments.without_reason(source)
  end

  def test_a_comment_that_restores_needs_no_reason_and_an_ordinary_comment_is_not_one
    source = "# Stryker restore all\n# Stryker is the tool\n# stryker disable all\n# @Stryker disable all\n"

    assert_empty Mutation::Comments.without_reason(source)
  end

  def test_every_comment_in_lib_gives_its_reason
    found = Dir.glob("lib/**/*.rb", base: ROOT).to_h { |path| [path, Mutation::Comments.without_reason(File.read(File.join(ROOT, path)))] }.reject { |_, lines| lines.empty? }

    assert_empty found, "a Stryker disable comment gives its reason after a colon, as # Stryker disable next-line MUTATOR: REASON"
  end
end
