# frozen_string_literal: true

# A stand-in for the tools Fledge::Command runs, at that seam: while the
# block of #recording_commands runs, Command.run and Command.read start
# nothing and record each command, as an array, so that a unit test reads
# back which tools a step started, in which order, and with what, on a
# computer that has none of them, and what the error would say to install
# when a tool is missing. The proc +answer+, given the command,
# gives what Command.run returns, or raises what a failed tool would;
# Command.read returns +read+.
# Threads may start commands.
module RecordedCommands
  # The commands Command.run was given, and those Command.read was given,
  # each in the order they arrived; and the +install+ each command was
  # given, by the command.
  Recorded = Struct.new(:runs, :reads, :hints)

  # Runs the block, and returns what it recorded.
  def recording_commands(read: "", answer: nil)
    lock = Mutex.new
    recorded = Recorded.new([], [], {})
    run, reading = Fledge::Command.method(:run), Fledge::Command.method(:read)
    Fledge::Command.define_singleton_method(:run) do |*command, install: nil, **|
      lock.synchronize do
        recorded.runs << command
        recorded.hints[command] = install
      end
      answer ? answer.call(*command) : ""
    end
    Fledge::Command.define_singleton_method(:read) do |*command, install: nil, **|
      lock.synchronize do
        recorded.reads << command
        recorded.hints[command] = install
      end
      read
    end
    yield
    recorded
  ensure
    Fledge::Command.define_singleton_method(:run, run)
    Fledge::Command.define_singleton_method(:read, reading)
  end
end
