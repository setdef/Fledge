# frozen_string_literal: true

# A command started in a process group of its own, so that ending it ends
# everything it started too. The fast check before a push (bin/check) and
# a leg of CI (tasks/parallel_runs.rb) start such commands, and a person
# who presses Ctrl-C, or a program that sends SIGTERM, to the process
# that started them must find none left running.
#
# A terminal sends Ctrl-C to its foreground process group, so a command in
# a group of its own never sees it: the process that started the command
# ends it, with .stop. On Windows a command with a process group of its
# own (CREATE_NEW_PROCESS_GROUP) has Ctrl-C turned off in the same way,
# and Windows has no group to signal, so .stop asks taskkill for the
# command's tree instead.
module ProcessTree
  # How many seconds a command has to end after TERM, before KILL.
  GRACE = 5

  # Starts +command+ (what Process.spawn takes, an environment first and
  # options last, if any) in a process group of its own, and answers its
  # pid. +windows+ says which system's way to ask for the group.
  def self.spawn(*command, windows: Gem.win_platform?, **)
    group = windows ? { new_pgroup: true } : { pgroup: true }
    Process.spawn(*command, **group, **)
  end

  # Runs +command+ (as .spawn takes it) and answers whether it passed. An
  # exception raised while it runs, such as Interrupt, ends the command
  # and everything it started before it goes on.
  def self.run(*command, windows: Gem.win_platform?, **)
    pid = spawn(*command, windows:, **)
    begin
      Process.wait2(pid).last.success?
    ensure
      stop([pid], windows:)
    end
  end

  # Ends each of +pids+, started by .spawn, and everything it started:
  # TERM to its group, and KILL to what is left of it after +grace+
  # seconds; on Windows, taskkill's end of the tree. Reaps each pid
  # itself when nothing else has, so that the group is gone when this
  # answers.
  def self.stop(pids, windows: Gem.win_platform?, grace: GRACE)
    pids = pids.reject { |pid| finished?(pid) && !alive?(pid, windows:) }
    end_trees(pids, windows:, signal: "TERM")
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + grace
    while pids.any? { |pid| !gone?(pid, windows:) } && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
      sleep 0.05
    end
    end_trees(pids.reject { |pid| gone?(pid, windows:) }, windows:, signal: "KILL")
  end

  # Whether the command of +pid+ has ended, reaping it if it has.
  def self.finished?(pid)
    Process.wait2(pid, Process::WNOHANG) ? true : false
  rescue Errno::ECHILD
    true
  end

  # Whether anything of the group of +pid+ still runs. Windows has no
  # group to ask, so it answers false there.
  def self.alive?(pid, windows:)
    return false if windows

    Process.kill(0, -pid)
    true
  rescue Errno::ESRCH
    false
  rescue Errno::EPERM
    # kill(2) fails with EPERM when the caller may not signal the group's
    # members, which are another account's processes. This process started
    # the command, so a member of its group is its own to signal; once the
    # command has ended, another account's process holding the group's ID
    # is not a leftover of the command, and nothing can be done to it.
    false
  end

  # Whether the command of +pid+ and everything it started have ended.
  def self.gone?(pid, windows:)
    finished?(pid) && !alive?(pid, windows:)
  end

  # Sends +signal+ to the group of each of +pids+, or on Windows has one
  # taskkill end all their trees, which has no TERM, and force them: one
  # taskkill for each tree would take as many times as long.
  def self.end_trees(pids, windows:, signal:)
    return if pids.empty?

    if windows
      system("taskkill", "/T", "/F", *pids.flat_map { |pid| ["/PID", pid.to_s] }, %i[out err] => File::NULL)
    else
      pids.each { |pid| signal_group(pid, signal) }
    end
  end

  # Sends +signal+ to the group of +pid+, if it still has a member.
  private_class_method def self.signal_group(pid, signal)
    Process.kill(signal, -pid)
  rescue Errno::ESRCH
    nil
  end
end
