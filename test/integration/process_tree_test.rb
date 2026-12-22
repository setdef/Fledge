# frozen_string_literal: true

require_relative "../test_helper"
require "rbconfig"
require_relative "../../tasks/parallel_runs"
require_relative "../../tasks/process_tree"

# That stopping what tasks/process_tree.rb started stops everything it
# started, with real processes: a command that starts another, as a rake
# task that starts a test run does, and one that ignores TERM.
class ProcessTreeTest < Minitest::Test
  # A Ruby that writes its pid to +pidfile+, then starts a second that
  # writes its own to +child_pidfile+ and sleeps, and waits for it.
  # +trap+ is Ruby that runs first in the second.
  def parent_program(pidfile, child_pidfile, trap: "")
    child = "#{trap}; File.write(#{child_pidfile.inspect}, Process.pid.to_s); sleep"
    "File.write(#{pidfile.inspect}, Process.pid.to_s); Process.wait(Process.spawn(#{RbConfig.ruby.inspect}, '-e', #{child.inspect}))"
  end

  # Bundler's -r, which bundle exec puts in RUBYOPT for every Ruby it
  # starts. Each of these tests starts up to five Rubies that need only
  # the standard library, and on a computer under load Bundler's setup
  # took one of them 2.5 seconds, 20 times what Ruby takes without it.
  BUNDLER_SETUP = %r{\A-r\S*bundler/setup\z}

  def setup
    @dir = Dir.mktmpdir
    @pids = []
    @rubyopt = ENV.fetch("RUBYOPT", nil)
    options = @rubyopt.to_s.split.grep_v(BUNDLER_SETUP).join(" ")
    ENV["RUBYOPT"] = options.empty? ? nil : options
  end

  def teardown
    @pids.each { |pid| ProcessTree.stop([pid], grace: 0) }
    FileUtils.rm_rf(@dir)
    ENV["RUBYOPT"] = @rubyopt
  end

  def pidfile(name) = File.join(@dir, name)

  # The pid in +path+, once its program has written it.
  def pid_in(path)
    Timeout.timeout(30) { sleep 0.05 until File.exist?(path) && !File.zero?(path) }
    Integer(File.read(path))
  end

  def running?(pid)
    Process.kill(0, pid)
    true
  rescue Errno::ESRCH, Errno::EPERM
    false
  end

  # Whether +pid+ has gone, which Windows' answers once Process.kill finds no process.
  def gone?(pid)
    Timeout.timeout(10) { sleep 0.05 while running?(pid) }
    true
  rescue Timeout::Error
    false
  end

  def test_stopping_a_command_stops_the_command_it_started
    pid = ProcessTree.spawn(RbConfig.ruby, "-e", parent_program(pidfile("parent"), pidfile("child")))
    @pids << pid
    child = pid_in(pidfile("child"))
    ProcessTree.stop([pid])

    assert gone?(pid_in(pidfile("parent")))
    assert gone?(child)
  end

  def test_the_programs_it_starts_do_not_load_bundler
    pid = ProcessTree.spawn(RbConfig.ruby, "-e", "File.write(#{pidfile('loaded').inspect}, $LOADED_FEATURES.grep(/bundler/).size.to_s)")
    @pids << pid
    Process.wait(pid)

    assert_equal "0", File.read(pidfile("loaded"))
  end

  def test_a_group_that_another_account_holds_is_not_alive
    kill = Process.method(:kill)
    Process.define_singleton_method(:kill) { |*| raise Errno::EPERM }
    begin
      refute ProcessTree.alive?(1, windows: false)
    ensure
      # Restoring Process.kill redefines the stub, which Ruby warns about under -w.
      verbose, $VERBOSE = $VERBOSE, nil
      Process.define_singleton_method(:kill, kill)
      $VERBOSE = verbose
    end
  end

  def test_a_command_that_ignores_term_is_killed_after_the_grace
    trap = "Signal.trap('TERM', 'IGNORE')"
    pid = ProcessTree.spawn(RbConfig.ruby, "-e", parent_program(pidfile("parent"), pidfile("child"), trap:))
    @pids << pid
    child = pid_in(pidfile("child"))
    ProcessTree.stop([pid], grace: 1)

    assert gone?(child)
  end

  def test_run_answers_whether_the_command_passed
    assert ProcessTree.run(RbConfig.ruby, "-e", "exit 0")
    refute ProcessTree.run(RbConfig.ruby, "-e", "exit 3")
  end

  def test_an_exception_while_run_waits_stops_the_command_it_started
    waiter = Thread.new do
      ProcessTree.run(RbConfig.ruby, "-e", parent_program(pidfile("parent"), pidfile("child")))
    rescue Interrupt
      :interrupted
    end
    child = pid_in(pidfile("child"))
    waiter.raise(Interrupt)

    assert_equal :interrupted, waiter.value
    assert gone?(child)
    assert gone?(pid_in(pidfile("parent")))
  end

  # Ctrl-C and SIGTERM end the process that runs the lanes with an
  # exception in its main thread, which this process would not survive, so
  # another Ruby runs them and raises Interrupt itself once both jobs are
  # up. Windows has no signal that runs a Ruby's handlers from outside.
  def test_ending_a_run_of_lanes_ends_every_process_it_started
    jobs = %w[one two].map { |name| "ParallelRuns::Job.new(name: #{name.inspect}, command: [#{RbConfig.ruby.inspect}, '-e', #{parent_program(pidfile(name), pidfile("#{name}-child")).inspect}])" }
    script = <<~RUBY
      require #{File.expand_path('../../tasks/parallel_runs', __dir__).inspect}
      main = Thread.current
      Thread.new do
        sleep 0.05 until %w[one-child two-child].all? { |name| File.exist?(File.join(#{@dir.inspect}, name)) && !File.zero?(File.join(#{@dir.inspect}, name)) }
        main.raise(Interrupt)
      end
      ParallelRuns.new(processes: 2, grouped: false).run_lanes([[#{jobs.first}], [#{jobs.last}]])
    RUBY
    pid = ProcessTree.spawn(RbConfig.ruby, "-e", script, %i[out err] => File::NULL)
    @pids << pid
    children = %w[one-child two-child].map { |name| pid_in(pidfile(name)) }
    Timeout.timeout(30) { Process.wait(pid) }

    children.each { |child| assert gone?(child) }
  end

  # The check's time limit ends what it started, down to the grandchildren.
  def test_the_limit_of_a_run_ends_every_process_it_started
    job = ParallelRuns::Job.new(name: "one", command: [RbConfig.ruby, "-e", parent_program(pidfile("limit"), pidfile("limit-child"))])
    clock = -> { (File.exist?(pidfile("limit-child")) && !File.zero?(pidfile("limit-child"))) ? 1 : 0 }
    runs = ParallelRuns.new(processes: 2, out: StringIO.new, grouped: false, clock:)

    _, unfinished = Timeout.timeout(30) { runs.run_within(1, [job]) }

    assert_equal %w[one], unfinished.map(&:name)
    assert gone?(pid_in(pidfile("limit-child")))
    assert gone?(pid_in(pidfile("limit")))
  end
end
