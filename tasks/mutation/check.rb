# frozen_string_literal: true

require_relative "record"
require_relative "report"

module Mutation
  # What a run of Stryker (for Ruby) is held to: for each file it covers,
  # the Report has no more changes that no test runs, and none more that
  # every test passes, than the Record lists, and no fewer, since a file
  # that improves is recorded in the push that improves it. A comment that
  # turns a change off must give its reason, and a change whose run ended
  # in an error says nothing of the tests, so a file with one can't be
  # counted.
  class Check
    # What a Check found in +file+: its +kind+ (:worse, :behind,
    # :unexplained, or :inconclusive) and the +message+ that says what to
    # do, which #to_s gives.
    Finding = Data.define(:kind, :file, :message) do
      def to_s = message
    end

    # Where the record is, in the words of a message.
    RECORD = Record::PATH

    # The command that writes the record.
    RECORD_COMMAND = "bundle exec rake mutation:record"

    # A check of +report+ against +record+.
    def initialize(report:, record:)
      @report = report
      @record = record
    end

    # Every Finding for +files+, in the order of the files.
    def findings(files)
      files.sort.flat_map { |file| of(file) }
    end

    # The Record that +files+, and +dropped+, change this record into: the
    # report's counts for each of +files+, and nothing for a file in
    # +dropped+, which is gone. Raises Error, saying why, when any file
    # is worse than the record lists it, since the record never gets
    # worse, unless this is the +first+ record, which has nothing to be
    # worse than.
    def record(files, dropped:, first: false)
      refused = findings(files).reject { |finding| finding.kind == :behind || (first && finding.kind == :worse) }
      raise Error, refused.join("\n") unless refused.empty?

      @record.with(files.to_h { |file| [file, @report.counts(file)] }, dropped:)
    end

    private def of(file)
      counts = @report.counts(file)
      listed = @record.counts(file)
      [*unexplained(file), *inconclusive(file), *worse(file, counts, listed), *behind(file, counts, listed)]
    end

    private def unexplained(file)
      @report.unexplained(file).map do |mutant|
        where = "#{mutant.file}:#{mutant.line}:#{mutant.column}"
        how = "write it after the mutator's name, as # Stryker disable next-line #{mutant.mutator}: REASON"
        Finding.new(kind: :unexplained, file:, message: "#{where} turns off a change with no reason: #{how}")
      end
    end

    private def inconclusive(file)
      errored = @report.inconclusive(file)
      return [] if errored.empty?

      what = "#{count(errored, 'change')} whose run ended in an error that says nothing of the tests, so its counts can't be trusted"
      [Finding.new(kind: :inconclusive, file:, message: "#{file} has #{what}. Run the check again; each is below:\n#{lines(errored)}")]
    end

    private def worse(file, counts, listed)
      found = []
      found << change(file, @report.uncovered(file), listed.uncovered, "no test runs", "a test that runs it") if counts.uncovered > listed.uncovered
      if counts.survived > listed.survived
        survivors = @report.survivors(file)
        remedy = "a test that fails for it, or a comment beside it that says why no test can " \
          "(# Stryker disable next-line #{survivors.first.mutator}: REASON)"
        found << change(file, survivors, listed.survived, "every test passes", remedy)
      end
      found
    end

    private def change(file, mutants, listed, what, remedy)
      has = "#{file} has #{count(mutants, 'change')} that #{what}, and #{RECORD} lists #{listed}"
      Finding.new(kind: :worse, file:, message: "#{has}. Each is below; #{remedy} brings the count down:\n#{lines(mutants)}")
    end

    private def behind(file, counts, listed)
      return [] if counts.uncovered > listed.uncovered || counts.survived > listed.survived || counts == listed

      better = []
      better << "#{changes(counts.uncovered)} that no test runs (it lists #{listed.uncovered})" if counts.uncovered < listed.uncovered
      better << "#{changes(counts.survived)} that every test passes (it lists #{listed.survived})" if counts.survived < listed.survived
      [
Finding.new(kind: :behind, file:,
  message: "#{file} is better than #{RECORD} lists it: #{better.join(' and ')}. Run `#{RECORD_COMMAND}` and commit #{RECORD} with this change."),
]
    end

    private def count(mutants, word) = "#{mutants.size} #{(mutants.size == 1) ? word : "#{word}s"}"

    private def changes(number) = "#{number} #{(number == 1) ? 'change' : 'changes'}"

    private def lines(mutants) = mutants.map { |mutant| "  #{mutant}" }.join("\n")
  end
end
