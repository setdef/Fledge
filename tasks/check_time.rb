# frozen_string_literal: true

# The time the check before a push has: LIMIT seconds from when bin/check
# started, however busy the computer is, of which the last STOPPING are
# kept for ending what still runs and for what starts bin/check.
# bin/check hands its start to rake check through the environment, in
# STARTED: the monotonic clock is the computer's, so two processes read
# the same one.
class CheckTime
  LIMIT = 60
  STOPPING = 10
  STARTED = "FLEDGE_CHECK_STARTED"

  # The time of a check that +env+ says when it started, or one that
  # starts now. +clock+ answers the monotonic clock's seconds.
  def initialize(env: ENV, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) })
    @clock = clock
    @started = env[STARTED] ? Float(env[STARTED]) : clock.call
  end

  # The seconds left to check in, none rather than less.
  def left
    [@started + LIMIT - STOPPING - @clock.call, 0].max
  end

  # Counts from now.
  def restart
    @started = @clock.call
  end

  # What hands this start to another process.
  def to_env
    { STARTED => @started.to_s }
  end
end
