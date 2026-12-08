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
class TestDurations
  # A test's line in a job's log: the platform the step's name gives, the
  # test's class, and its seconds.
  LINE = /\A[^\t]*\t[^\t(]*\(([\w-]+)\)\t\S+ (\w+)#\w+ = ([\d.]+) s = /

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

  # Adds the tests of one job's log, +text+, as the run +run+.
  def add(text, run)
    text.each_line do |line|
      platform, name, seconds = line.match(LINE)&.captures
      file = @classes[name] if platform
      @seconds[platform][file][run] += seconds.to_f if file
    end
    self
  end

  # Each platform's files and their median seconds, sorted.
  def medians
    @seconds.sort.to_h do |platform, files|
      [platform, files.sort.to_h { |file, runs| [file, median(runs.values).round(1)] }]
    end
  end

  private def median(values)
    sorted = values.sort
    middle = sorted.size / 2
    sorted.size.odd? ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: ruby tasks/test_durations.rb LOG..." if ARGV.empty?
  durations = TestDurations.new(TestDurations.classes(Dir.pwd))
  ARGV.each_with_index { |log, index| durations.add(File.read(log, mode: "rb").force_encoding(Encoding::UTF_8).scrub, index) }
  header = "# Each test file's median seconds on each platform, from trunk's runs of\n# ci.yml (tasks/test_durations.rb writes it, tasks/parallel_runs.rb reads it).\n"
  File.write("test/durations.yml", header + YAML.dump(durations.medians))
end
