# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/unit_check"

# Where the check keeps the passes of the unit tests (tasks/unit_check.rb),
# and where it runs every unit test through rake test, given the system's
# answer to whether Ruby forks, so that every system runs these.
class UnitCheckPossibleTest < Minitest::Test
  def test_passes_are_kept_where_ruby_forks_and_the_path_has_no_space
    assert UnitCheck.possible?("/work/fledge", forks: true)
  end

  def test_passes_are_not_kept_where_ruby_cannot_fork
    refute UnitCheck.possible?("/work/fledge", forks: false)
  end

  # Ruby splits RUBYOPT at spaces and doesn't read quotes in it, so the record
  # that RUBYOPT starts can't name such a checkout.
  def test_passes_are_not_kept_in_a_checkout_whose_path_holds_a_space
    refute UnitCheck.possible?("/my work/fledge", forks: true)
  end

  def test_this_system_answers_whether_ruby_forks_as_it_does
    assert_equal Process.respond_to?(:fork), UnitCheck.possible?("/work/fledge")
  end
end
