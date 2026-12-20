# frozen_string_literal: true

require "yaml"
require_relative "test_tiers"

# Writes test/durations.yml, each test file's seconds on each platform,
# which tasks/parallel_runs.rb balances a job's processes by, from the logs
# of trunk's runs of ci.yml, where Minitest's --verbose prints each test's
# seconds as "Class#test_name = 1.23 s = .".
#
#   ruby tasks/test_durations.rb LOG...
#
# reads each job log (gh run view --job ID --log) whose lines hold, in
# the step's name, "Run the tests (PLATFORM)", and writes, for each
# platform and file, the median of the file's seconds in the runs that
# ran it. Run it on trunk's runs of the last 30 days when a job's
# processes drift apart.
#
#   ruby tasks/test_durations.rb --platform PLATFORM LOG...
#
# reads logs that Minitest's --verbose wrote on a computer of PLATFORM
# (bundle exec rake test TESTOPTS=--verbose, on that computer, once for
# each log) and writes the median of each file's seconds in them as
# PLATFORM's, leaving every other platform's, and PLATFORM's files the
# logs lack, as they were. The fast check before a push splits the unit
# tests of a computer whose Ruby can't fork by these seconds
# (tasks/check_steps.rb).
class TestDurations
  # A test's line in a job's log: the platform the step's name gives, the
  # test's class, and its seconds.
  LINE = /\A[^\t]*\t[^\t(]*\(([\w-]+)\)\t\S+ (\w+)#\w+ = ([\d.]+) s = /

  # A test's line in the output of Minitest's --verbose on one computer:
  # the test's class and its seconds.
  PLAIN = /\A(\w+)#\w+ = ([\d.]+) s = /

  # Every test class's file under +root+, by the class's own name.
  def self.classes(root)
    TestTiers.all(root).each_with_object({}) do |file, found|
      File.read(File.join(root, file)).scan(/^\s*class (?:\w+::)*(\w+)\s*</) { |(name)| found[name] ||= file }
    end
  end

  # +classes+ is what .classes returned.
  def initialize(classes)
    @classes = classes
    @seconds = Hash.new { |platforms, platform| platforms[platform] = Hash.new { |files, file| files[file] = Hash.new(0.0) } }
  end

  # Adds the tests of one job's log, +text+, as the run +run+; or, with
  # +platform+, those of Minitest's --verbose output on a computer of
  # +platform+.
  def add(text, run, platform: nil)
    text.each_line do |line|
      found, name, seconds = read(line, platform)
      file = @classes[name] if found
      @seconds[found][file][run] += seconds.to_f if file
    end
    self
  end

  # Each platform's files and their median seconds, sorted.
  def medians
    @seconds.sort.to_h do |platform, files|
      [platform, files.sort.to_h { |file, runs| [file, median(runs.values).round(1)] }]
    end
  end

  # Each platform's files and seconds in +old+, with those of +medians+
  # (what #medians answers) in place of them: a platform's files that
  # +medians+ lacks keep their seconds.
  def self.merge(old, medians)
    old.merge(medians) { |_platform, before, after| before.merge(after).sort.to_h }.sort.to_h
  end

  # The platform, test class, and seconds of +line+, or none when it is
  # not a test's.
  private def read(line, platform)
    return line.match(LINE)&.captures unless platform

    name, seconds = line.match(PLAIN)&.captures
    [platform, name, seconds] if name
  end

  private def median(values)
    sorted = values.sort
    middle = sorted.size / 2
    sorted.size.odd? ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
  end
end

if $PROGRAM_NAME == __FILE__
  platform = ARGV.shift(2).last if ARGV.first == "--platform"
  abort "usage: ruby tasks/test_durations.rb [--platform PLATFORM] LOG..." if ARGV.empty?
  durations = TestDurations.new(TestDurations.classes(Dir.pwd))
  ARGV.each_with_index { |log, index| durations.add(File.read(log, mode: "rb").force_encoding(Encoding::UTF_8).scrub, index, platform:) }
  medians = durations.medians
  medians = TestDurations.merge(YAML.safe_load_file("test/durations.yml"), medians) if platform
  header = "# Each test file's median seconds on each platform, from trunk's runs of\n# ci.yml and runs of the unit tests on a computer of the platform\n# (tasks/test_durations.rb writes it, tasks/parallel_runs.rb reads it).\n"
  File.write("test/durations.yml", header + YAML.dump(medians))
end
