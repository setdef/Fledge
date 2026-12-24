# frozen_string_literal: true

require "timeout"

# Whether the processes a test started have ended. On Windows,
# Process.kill(0, pid) raises no error for a process that has ended and
# been waited on while anything else holds a handle to it, since Ruby only
# opens the process (kill, in win32/win32.c at v4.1.0-preview2). So a
# test that has just ended a process asks until the answer is no.
module ProcessChecks
  def running?(pid)
    Process.kill(0, pid)
    true
  rescue Errno::ESRCH, Errno::EPERM
    false
  end

  # Whether +pid+ is gone within 10 seconds.
  def gone?(pid)
    Timeout.timeout(10) { sleep 0.05 while running?(pid) }
    true
  rescue Timeout::Error
    false
  end
end
