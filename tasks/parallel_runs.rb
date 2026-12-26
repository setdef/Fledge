# frozen_string_literal: true

# Run as a program, this sets up the bundle before it loads anything, so
# that a plain ruby finds the gems Gemfile takes from git.
if $PROGRAM_NAME == __FILE__
  ENV["BUNDLE_GEMFILE"] ||= File.expand_path("../Gemfile", __dir__)
  require "bundler/setup"
end

require "etc"
require "rbconfig"
require "tmpdir"
require "yaml"
require_relative "process_tree"
require_relative "test_tiers"

# Runs a job's tests or builds in one process per CPU, each process's
# output in a file of its own, printed whole when it ends, so that one
# process's lines never land among another's. It fails when any process
# failed, naming each.
#
#   ruby tasks/parallel_runs.rb unit PLATFORM [-- MINITEST_OPTIONS]
#   ruby tasks/parallel_runs.rb integration PLATFORM [-- MINITEST_OPTIONS]
#
# runs every test file of the tier (tasks/test_tiers.rb), in as many processes as the computer has CPUs, each
# given files whose durations on PLATFORM (test/durations.yml) add up near
# the others', a file that alone takes more than a process's share split
# into its tests, then the files of ALONE one at a time, after the rest.
#
#   ruby tasks/parallel_runs.rb builds OUT [--only "APP APP"] APP...
#
# builds each APP with fledge build, as many at once as the computer has
# CPUs, each into OUT/ and the app's folder's name, a folder of its own;
# with --only, only the APPs it lists.
#
# A run that an exception ends, such as the Interrupt of Ctrl-C or the
# SignalException of SIGTERM, ends every process it started and what they
# started (tasks/process_tree.rb) before the exception goes on, so a
# stopped run leaves nothing running. SIGKILL gives it no such chance.
class ParallelRuns
  # One process: its name, for the log, its command, an array that no
  # shell reads (an environment first, if any), and whether its output is
  # printed only when it fails. A job with a +summary+ fails too when its
  # output has no line that matches it, whatever status its process ends
  # with.
  Job = Data.define(:name, :command, :quiet, :summary) do
    def initialize(name:, command:, quiet: false, summary: nil) = super
  end

  # What a process did: its job, whether it passed, its seconds, and its
  # output.
  Result = Data.define(:job, :passed, :seconds, :output)

  # The test files that need the desktop to themselves, which run one at
  # a time once the rest have finished: each opens an app bundle with
  # Launch Services (open -n -W), which shipped_libraries_test.rb failed
  # to do beside three other processes on a Mac.
  ALONE = %w[test/integration/appkit_document_test.rb test/integration/shipped_libraries_test.rb].freeze

  # Each test file's seconds on each platform, from trunk's runs
  # (tasks/test_durations.rb).
  DURATIONS = "test/durations.yml"

  # The variable that names, to every test process of one run, the folder
  # where they share the apps they build (test/support/shared_builds.rb),
  # since a file split by its tests would otherwise build its apps once in
  # each process.
  BUILDS = "FLEDGE_TEST_BUILDS"

  # Splits +files+ into +count+ groups whose seconds (+seconds+, by file;
  # a file it lacks counts as the median of those it has) add up near each
  # other: the longest file first, each into the group with the fewest
  # seconds so far. Empty groups are left out.
  def self.balance(files, seconds, count)
    estimated = estimate(files, seconds)
    groups = Array.new(count) { [0.0, []] }
    files.sort_by { |file| [-estimated.fetch(file), file] }.each do |file|
      group = groups.min_by(&:first)
      group[0] += estimated.fetch(file)
      group[1] << file
    end
    groups.map(&:last).reject(&:empty?)
  end

  # Each of +files+ and its seconds (+seconds+, by file), a file it lacks
  # counted as the median of those it has.
  def self.estimate(files, seconds)
    known = seconds.values_at(*files).compact.sort
    guess = known.empty? ? 1.0 : known[known.size / 2]
    files.to_h { |file| [file, seconds.fetch(file, guess)] }
  end

  # Each of +files+ and its seconds, or, for a file that alone takes more
  # than a process's share of +seconds+ among +count+ processes, and so
  # would set the floor for every number of them, each of its tests
  # (+tests+, by file, as "Class#test"), as "FILE TEST", with an even part
  # of its file's seconds.
  def self.units(files, seconds, count, tests)
    estimated = estimate(files, seconds)
    share = estimated.values.sum / count
    estimated.each_with_object({}) do |(file, own), units|
      named = tests.fetch(file, [])
      next units[file] = own unless own > share && named.size > 1

      named.each { |test| units["#{file} #{test}"] = own / named.size }
    end
  end

  # The tests of the one Minitest class that +text+, a test file, defines,
  # as "Class#test"; none when it defines another number of them.
  def self.test_names(text)
    classes = text.scan(/^class (\w+) < Minitest::Test$/).flatten
    return [] unless classes.size == 1

    text.scan(/^  def (test_\w+)/).flatten.map { |test| "#{classes.first}##{test}" }
  end

  # The command that runs +units+ (from .units) in one Ruby, as
  # Minitest::TestTask runs them, with Ruby's warnings on, passing +options+
  # to Minitest, and leaving out the tests of a split file (+tests+, by
  # file) that other processes run.
  def self.test_command(units, options = [], tests = {})
    parts = units.map { |unit| unit.split(" ", 2) }
    files = parts.map(&:first).uniq
    split = parts.select { |part| part.size == 2 }
    others = split.map(&:first).uniq.flat_map { |file| tests.fetch(file, []) } - split.map(&:last)
    excluded = others.empty? ? [] : ["--exclude", "/\\A(?:#{others.map { |test| Regexp.escape(test) }.join('|')})\\z/"]
    requires = ["require 'minitest/autorun'", *files.map { |file| "require './#{file}'" }].join("; ")
    [RbConfig.ruby, "-w", "-I#{%w[lib test .].join(File::PATH_SEPARATOR)}", "-e", requires, "--", *options, *excluded]
  end

  # Each test file's seconds on +platform+ (DURATIONS), none for a
  # platform it doesn't list.
  def self.durations(platform, path = DURATIONS)
    File.exist?(path) ? YAML.safe_load_file(path).fetch(platform, {}) : {}
  end

  # The jobs that run +files+ in +count+ processes, split by their
  # +seconds+ (.balance and .units), passing +options+ to Minitest. The
  # files are relative to +root+, and a job runs in the folder it is
  # started in, which holds them as +root+ does.
  def self.test_jobs(files, seconds, count, options = [], root: Dir.pwd)
    tests = files.to_h { |file| [file, test_names(File.read(File.join(root, file)))] }
    units = units(files, seconds, count, tests)
    groups = balance(units.keys, units, count)
    groups.each_with_index.map { |group, index| Job.new(name: "tests #{index + 1} of #{groups.size}", command: test_command(group, options, tests)) }
  end

  # How many processes #run and #run_within start at once.
  attr_reader :processes

  # +out+ answers puts, for each process's output and the summary;
  # +runner+ runs a command and answers its combined output and whether
  # it passed. With +grouped+, each output follows a line that opens a
  # group of a CI log (GitHub Actions' ::group::), which its log folds;
  # without, a line that says what ran and how it ended, for a terminal.
  #
  # +clock+ answers the time in seconds, and +pause+ waits a moment, for
  # #run_within's limit.
  def initialize(processes: Etc.nprocessors, out: $stdout, runner: method(:capture), grouped: true,
    clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, pause: -> { sleep 0.05 }
  )
    @clock = clock
    @pause = pause
    @processes = processes
    @out = out
    @runner = runner
    @grouped = grouped
    @lock = Mutex.new
    @started = []
    @over = false
  end

  # Runs +jobs+, at most this many at once, printing each one's output
  # when it ends; returns the results in the order of +jobs+.
  def run(jobs)
    queue = Queue.new
    jobs.each { |job| queue << job }
    queue.close
    results = {}
    threads = Array.new([@processes, jobs.size].min) do
      Thread.new do
        while (job = queue.pop)
          finish(job, results)
        end
      end
    end
    wait(threads)
    jobs.map { |job| results.fetch(job) }
  end

  # Runs +jobs+, in the order given, as many at once as there are
  # processes, for +seconds+ at most: then it ends every process still
  # running and what each started, and starts no other. A job that fails
  # leaves the rest to run. Prints each job's output when it ends; returns
  # the results of the jobs that ended in time, and the jobs that didn't,
  # each in the order given. With no seconds left, none starts.
  def run_within(seconds, jobs)
    return [[], jobs] unless seconds.positive?

    deadline = @clock.call + seconds
    queue = jobs.each_with_object(Queue.new) { |job, waiting| waiting << job }.tap(&:close)
    results = {}
    threads = Array.new([@processes, jobs.size].min) { Thread.new { drain(queue, results) } }
    await(threads, deadline)
    [jobs.filter_map { |job| results[job] }, jobs.reject { |job| results.key?(job) }]
  end

  private def drain(queue, results)
    while !@over && (job = queue.pop)
      finish(job, results)
    end
  end

  # Waits for +threads+ until the clock reads +deadline+; whatever ends the
  # wait ends the processes still running.
  private def await(threads, deadline)
    @pause.call while threads.any?(&:alive?) && @clock.call < deadline
  ensure
    @lock.synchronize { @over = true }
    stop(threads)
  end

  # Whether every one of +results+ passed, saying which did not.
  def passed?(results)
    failed = results.reject(&:passed)
    @out.puts(failed.empty? ? "Every process passed." : "Failed: #{failed.map { |result| result.job.name }.join(', ')}")
    failed.empty?
  end

  private def finish(job, results)
    result = time(job)
    @lock.synchronize do
      next if @over

      report(result)
      results[job] = result
    end
  end

  # Waits for +threads+; whatever ends the wait, ends the processes still
  # running and the threads that wait for them.
  private def wait(threads)
    threads.each(&:join)
  ensure
    stop(threads)
  end

  private def stop(threads)
    ProcessTree.stop(@lock.synchronize { @started.dup }, grace: 1)
    threads.each(&:kill)
  end

  private def time(job)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    output, passed = @runner.call(job.command)
    if passed && job.summary && !output.match?(job.summary)
      output, passed = "#{output}It ended with status 0 before its summary, as a test that exits ends CI's run.\n", false
    end
    Result.new(job:, passed:, seconds: Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, output:)
  end

  private def report(result)
    return if result.job.quiet && result.passed

    seconds = "#{result.passed ? 'passed' : 'FAILED'} in #{result.seconds.round}s"
    @out.puts(@grouped ? "::group::#{result.job.name}: #{seconds}" : "== #{result.job.name}: #{seconds}")
    @out.puts result.output
    @out.puts "::endgroup::" if @grouped
  end

  # The output and whether the command passed; a command that can't start
  # fails with the reason as its output, so that one missing tool fails its
  # own job and no other.
  private def capture(command)
    Dir.mktmpdir("parallel-run") do |dir|
      log = File.join(dir, "output.txt")
      passed = start(command, log)
      [File.read(log, mode: "rb").force_encoding(Encoding::UTF_8).scrub, passed]
    end
  end

  private def start(command, log)
    # Started under the lock, so that #run_within, ending, either sees the
    # process or has it never start.
    pid = @lock.synchronize do
      next if @over

      ProcessTree.spawn(*command, %i[out err] => [log, "w"], :in => File::NULL).tap { |started| @started << started }
    end
    return false unless pid

    begin
      Process.wait2(pid).last.success?
    rescue Errno::ECHILD
      false
    ensure
      @lock.synchronize { @started.delete(pid) }
    end
  rescue SystemCallError => e
    File.write(log, "#{command.grep(String).first}: #{e.message}\n")
    false
  end
end

if $PROGRAM_NAME == __FILE__
  command, *rest = ARGV
  runs = ParallelRuns.new
  case command
  when "unit", "integration"
    platform = rest.shift
    rest.shift if rest.first == "--"
    files = TestTiers.files(command.to_sym, Dir.pwd)
    alone = ParallelRuns::ALONE & files
    jobs = ParallelRuns.test_jobs(files - alone, ParallelRuns.durations(platform), runs.processes, rest)
    passed = Dir.mktmpdir("built-apps") do |builds|
      ENV[ParallelRuns::BUILDS] = builds
      results = runs.run(jobs)
      results += ParallelRuns.new(processes: 1).run(alone.map { |file| ParallelRuns::Job.new(name: file, command: ParallelRuns.test_command([file], rest)) })
      runs.passed?(results)
    end
    exit(passed ? 0 : 1)
  when "builds"
    out = rest.shift
    only = (rest.first == "--only") ? rest[1].split : nil
    rest.shift(2) if only
    apps = only ? rest.select { |app| only.include?(app.sub(%r{/exe/.*\z}, "")) } : rest
    puts "No app to build." if apps.empty?
    jobs = apps.map do |app|
      ParallelRuns::Job.new(name: app, command: [RbConfig.ruby, "-I", "lib", "exe/fledge", "build", "-o", File.join(out, File.basename(app)), app])
    end
    exit(runs.passed?(runs.run(jobs)) ? 0 : 1)
  else
    abort "usage: ruby tasks/parallel_runs.rb unit|integration PLATFORM [-- OPTIONS] | builds OUT [--only \"APP ...\"] APP..."
  end
end
