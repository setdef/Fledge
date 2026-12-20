# frozen_string_literal: true

require_relative "../test/test_helper"
require_relative "used_code_tests" if defined?(UsedCode) && UsedCode.started?
require "json"
require "stringio"
require "tmpdir"

# Runs each test file named on the command line in a process of its own,
# forked from this one once it has loaded test/test_helper.rb, so that
# nothing one file's tests leave in memory, such as an archive
# FakeRuntime.pack packed once for every test after it, reaches another
# file's tests. Run it with the flags rake test gives Ruby:
#
#   ruby -w -Ilib -Itest tasks/file_forks.rb test/a_test.rb test/b_test.rb
#
# Each process runs its file's tests through Minitest, as rake test does,
# with the seed in SEED or one this process picks, and prints its
# progress. This process prints each failure and the counts of them all
# at the end, and fails when a file's process does. When the check
# records the code the tests use (tasks/used_code.rb), what this process
# loaded counts for every file, and what each forked process ran for its
# file alone.
module FileForks
  # What a forked process tells the one that forked it, in the file at
  # +path+: its counts, and each failure as Minitest prints it.
  class Tally < Minitest::StatisticsReporter
    def initialize(path)
      super(StringIO.new)
      @path = path
    end

    # Writes the tally once the tests have run.
    def report
      super
      counts = { "runs" => count, "assertions" => assertions, "failures" => failures, "errors" => errors, "skips" => skips }
      File.write(@path, JSON.generate(counts.merge("failed" => results.reject(&:skipped?).map(&:to_s))))
    end
  end

  # The counts each tally holds, in the order Minitest prints them.
  COUNTS = %w[runs assertions failures errors skips].freeze

  class << self
    # Where the forked process running now writes its tally (Tally), or
    # nil in the process that forks them.
    attr_accessor :tally
  end

  # Runs each of +files+ in a process of its own, one after another,
  # printing to +out+, and answers whether every file's tests passed.
  def self.run(files, out: $stdout)
    UsedCode.flush if defined?(UsedCode) && UsedCode.started?
    # Compacts and ages the heap, so that each forked process copies fewer
    # of this one's pages as it collects garbage.
    Process.warmup
    seed = ENV["SEED"] ||= (Random.new_seed % 0xFFFF).to_s
    out.print "Run options: --seed #{seed}\n\n# Running:\n\n"
    out.flush
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Dir.mktmpdir("file-forks") do |folder|
      ran = files.each_with_index.map { |file, index| forked(file, File.join(folder, "#{index}.json")) }
      report(ran, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, out)
    end
  end

  # Runs +file+'s tests in a forked process, which writes its tally to
  # +tally+, and answers the file, how its process ended, and the tally,
  # or nil when the process ended before its tests reported.
  private_class_method def self.forked(file, tally)
    pid = fork do
      FileForks.tally = tally
      path = File.expand_path(file)
      require path
      # A file that loads another test file for its classes, as
      # test_readers_test.rb does, runs only the tests it defines.
      Minitest::Runnable.runnables.select! { |runnable| runnable.name && Object.const_source_location(runnable.name)&.first == path }
      # Minitest's autorun runs the tests as this process exits.
    end
    _, status = Process.wait2(pid)
    [file, status, File.file?(tally) ? JSON.parse(File.read(tally)) : nil]
  end

  private_class_method def self.report(ran, seconds, out)
    tallies = ran.filter_map(&:last)
    broken = ran.reject(&:last).map { |file, status, _| "#{file}: its process ended with status #{status.exitstatus || status.termsig} before its tests reported" }
    failed = tallies.flat_map { |tally| tally.fetch("failed") } + broken
    counts = COUNTS.map { |count| "#{tallies.sum { |tally| tally.fetch(count) }} #{count}" }
    out.print "\n\nFinished in #{format('%.2f', seconds)}s.\n"
    failed.each.with_index(1) { |failure, number| out.print "\n#{format('%3d', number)}) #{failure}\n" }
    out.print "\n#{ran.size} files, #{counts.join(', ')}\n"
    ran.all? { |_, status, tally| status.success? && tally }
  end
end

module Minitest
  # Minitest calls this for the plugin named file_forks: in a forked
  # process, the tally takes the place of the summary, which this
  # process gives for every file at the end.
  def self.plugin_file_forks_init(_options)
    return unless FileForks.tally

    reporter.reporters.reject! { |reporter| reporter.is_a?(SummaryReporter) }
    reporter << FileForks::Tally.new(FileForks.tally)
  end

  register_plugin "file_forks"
end

if $PROGRAM_NAME == __FILE__
  files = ARGV.dup
  ARGV.clear
  passed = FileForks.run(files)
  $stdout.flush
  # Minitest's autorun would run every test this process loaded, which is
  # none, as it exits.
  exit!(passed)
end
