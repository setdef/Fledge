# frozen_string_literal: true

require_relative "../test_tiers"
require_relative "check"
require_relative "record"
require_relative "report"
require_relative "scope"

module Mutation
  # One run of the check over a Selection of files of lib/: Stryker (for
  # Ruby) tries each change to them against the unit tests (or a report
  # of an earlier run stands in), and a Check holds what it found to the
  # record, which the run writes instead when it is to record.
  class Run
    # A run in the repository at +root+ with +stryker+ (a Stryker), printing
    # the verdict to +out+ and what is wrong and the progress to +err+.
    def initialize(root:, stryker:, out: $stdout, err: $stderr)
      @root = root
      @stryker = stryker
      @out = out
      @err = err
    end

    # Runs the check over +selection+ and answers the exit status: 0 when
    # every file is as the record lists it, or, with +record+, once the
    # record is written; 1 otherwise. +reports+, JSON reports of earlier
    # runs, stand in for Stryker's run; otherwise its report is kept in
    # +out+, and it runs +concurrency+ runs at once when given.
    def call(selection, out:, record: false, reports: [], concurrency: nil)
      return nothing_to_try if selection.paths.empty?

      return first_part_refused if record && !File.file?(record_path) && !selection.whole

      listed = record ? recorded : Record.read(record_path)
      report = reports.empty? ? mutate(selection, out:, concurrency:) : Report.read(*reports)
      check = Check.new(report:, record: listed)
      record ? write(check, selection, first: !File.file?(record_path)) : verdict(check, selection)
    end

    private def first_part_refused
      @err.puts "#{Record::PATH} doesn't exist, and a first record from part of lib/ would hold every other file to zero: record from all of lib/ (--all)"
      1
    end

    private def nothing_to_try
      @out.puts "No file of lib/ changed, and none has a unit test that changed: there is nothing to try."
      0
    end

    private def mutate(selection, out:, concurrency:)
      return Report.new({}) if selection.files.empty?

      tests = TestTiers.files(:unit, @root)
      @err.puts "Trying the changes to #{files(selection.files.size)} of lib/ with Stryker (for Ruby) #{@stryker.version}, " \
        "against #{files(tests.size, 'unit test ')}: #{selection.files.join(' ')}"
      Report.read(@stryker.call(selection.files, tests:, out:, concurrency:))
    end

    private def verdict(check, selection)
      found = check.findings(selection.paths)
      if found.empty?
        @out.puts "#{files(selection.paths.size)} of lib/ #{selection.paths.one? ? 'is' : 'are'} as #{Record::PATH} lists #{selection.paths.one? ? 'it' : 'them'}."
        return 0
      end

      @err.puts found.join("\n\n")
      @err.puts "\n#{found.map(&:file).uniq.size} of #{files(selection.paths.size)} of lib/ #{found.map(&:file).uniq.one? ? 'differs' : 'differ'} from #{Record::PATH}."
      1
    end

    private def write(check, selection, first:)
      written = check.record(selection.files, dropped: selection.dropped, first:)
      path = record_path
      if File.file?(path) && File.read(path) == written.to_s
        @out.puts "#{Record::PATH} is as this run finds it."
      else
        File.write(path, written.to_s)
        @out.puts "Wrote #{Record::PATH}: #{files(written.files.size)} of lib/ #{written.files.one? ? 'has' : 'have'} changes that no test runs or that every test passes."
      end
      0
    rescue Error => e
      @err.puts e.message
      1
    end

    private def files(count, kind = "") = "#{count} #{kind}#{(count == 1) ? 'file' : 'files'}"

    private def recorded = File.file?(record_path) ? Record.read(record_path) : Record.new({})

    private def record_path = File.join(@root, Record::PATH)
  end
end
