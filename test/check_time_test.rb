# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/check_time"

# The time the check before a push has (tasks/check_time.rb), with a
# stand-in for the clock.
class CheckTimeTest < Minitest::Test
  def setup
    @now = 100.0
  end

  def check_time(env = {}) = CheckTime.new(env:, clock: -> { @now })

  # The last seconds of the limit are kept for ending what still runs.
  def test_the_time_left_counts_from_the_start_and_keeps_some_for_stopping
    started = check_time
    @now += 3

    assert_in_delta CheckTime::LIMIT - CheckTime::STOPPING - 3, started.left
  end

  def test_no_time_is_left_after_the_limit_rather_than_less_than_none
    started = check_time
    @now += CheckTime::LIMIT + 5

    assert_equal 0, started.left
  end

  # bin/check hands its start to rake check through the environment.
  def test_a_time_read_from_the_environment_another_wrote_counts_from_the_same_start
    env = check_time.to_env
    @now += 7

    assert_in_delta CheckTime::LIMIT - CheckTime::STOPPING - 7, check_time(env).left
  end

  def test_a_restart_counts_from_then
    started = check_time
    @now += 30
    started.restart

    assert_in_delta CheckTime::LIMIT - CheckTime::STOPPING, started.left
  end
end
