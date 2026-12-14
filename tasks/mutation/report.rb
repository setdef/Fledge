# frozen_string_literal: true

require "json"

module Mutation
  # What no test says about a file: +uncovered+ changes that no test runs,
  # and +survived+ ones that every test passes.
  Counts = Data.define(:uncovered, :survived) do
    # The counts of a file that has neither.
    def self.zero = new(uncovered: 0, survived: 0)

    def zero? = uncovered.zero? && survived.zero?
  end

  # A report that can't be read, a record that can't be kept, or a run
  # that can't be made, and what to do.
  class Error < StandardError; end

  # A command line that makes no sense.
  class UsageError < Error; end

  # A change Stryker (for Ruby) tried to make to a file: where it is
  # (+line+ and +column+, counted from 1), the +mutator+ that made it, the
  # +original+ text it replaces and the +replacement+, its +status+ (:survived,
  # :uncovered, :errored, or :ignored), and, for an ignored change, the
  # +reason+ the report gives.
  Mutant = Data.define(:file, :line, :column, :mutator, :original, :replacement, :status, :reason) do
    # The change in a sentence's words: where it is and what it does.
    def to_s
      "#{file}:#{line}:#{column} #{mutator}: #{shorten(original)} becomes #{shorten(replacement)}"
    end

    private def shorten(text)
      one = text.gsub("\n", "\\n")
      (one.size > 60) ? "`#{one[0, 59]}…`" : "`#{one}`"
    end
  end

  # What Stryker (for Ruby) found, read from its JSON report (the mutation
  # testing report schema; its docs/configuration.md, "The json reporter"):
  # for each file, the changes no test runs and the ones every test
  # passes, which a record is held to.
  class Report
    # The statuses the report gives, as this class names them. A change
    # killed, timed out, or invalid as Ruby is settled, and counts for
    # nothing.
    STATUSES = { "Survived" => :survived, "NoCoverage" => :uncovered, "RuntimeError" => :errored, "Ignored" => :ignored }.freeze

    # The reason a report gives for a change that a comment turned off
    # and that says why: none.
    NO_REASON = "Ignored using a comment"

    # The reports in the files at +paths+, as one: a file that two of
    # them list is the later one's, and no report is a report of no file.
    def self.read(*paths)
      paths.map { |path| parse(File.read(path), from: path) }.reduce(new({})) { |all, next_report| all.merge(next_report) }
    end

    # The report in +text+, which came from +from+.
    def self.parse(text, from: "the report")
      document = JSON.parse(text)
      raise Mutation::Error, "#{from} is no Stryker (for Ruby) report: it holds no files" unless document.is_a?(Hash) && document["files"].is_a?(Hash)

      new(document.fetch("files").to_h { |path, file| [path, mutants(path, file)] })
    rescue JSON::ParserError => e
      raise Mutation::Error, "#{from} is no Stryker (for Ruby) report: #{e.message.lines.first.strip}"
    end

    # Each mutant of +file+ (the report's entry for +path+).
    def self.mutants(path, file)
      lines = file.fetch("source").lines(chomp: true)
      file.fetch("mutants").map do |mutant|
        start, finish = mutant.fetch("location").values_at("start", "end")
        Mutant.new(file: path, line: start.fetch("line"), column: start.fetch("column"), mutator: mutant.fetch("mutatorName"),
          original: text_between(lines, start, finish), replacement: mutant.fetch("replacement"),
          status: STATUSES.fetch(mutant.fetch("status"), :settled), reason: mutant["statusReason"])
      end
    end
    private_class_method :mutants

    # The text of +lines+ from +start+ to +finish+, each a line and a
    # column counted from 1 in UTF-16 code units, as JavaScript counts
    # a string's index; +finish+ is just after the text.
    def self.text_between(lines, start, finish)
      first, last = start.fetch("line"), finish.fetch("line")
      (first..last).map do |number|
        units = lines.fetch(number - 1, "").encode("UTF-16LE").unpack("v*")
        from = (number == first) ? start.fetch("column") - 1 : 0
        to = (number == last) ? finish.fetch("column") - 1 : units.size
        units[from...to].pack("v*").force_encoding("UTF-16LE").encode("UTF-8", invalid: :replace, undef: :replace)
      end.join("\n")
    end
    private_class_method :text_between

    # A report of +by_file+, the mutants of each file by its path.
    def initialize(by_file)
      @by_file = by_file
    end

    # The files the report lists, sorted.
    def files = @by_file.keys.sort

    # Whether the report lists +file+.
    def file?(file) = @by_file.key?(file)

    # This report with the files of +other+ in place of its own.
    def merge(other)
      self.class.new(@by_file.merge(other.by_file))
    end

    # The Counts of +file+: zero for a file the report doesn't list.
    def counts(file)
      Counts.new(uncovered: uncovered(file).size, survived: survivors(file).size)
    end

    # The changes to +file+ that no test runs.
    def uncovered(file) = of(file, :uncovered)

    # The changes to +file+ that every test passes.
    def survivors(file) = of(file, :survived)

    # The changes to +file+ whose run ended in an error that says nothing
    # of the tests, so that a count of the file can't be trusted.
    def inconclusive(file) = of(file, :errored)

    # The changes to +file+ that a comment turns off with no reason.
    def unexplained(file)
      of(file, :ignored).select { |mutant| mutant.reason == NO_REASON }
    end

    protected def by_file = @by_file

    private def of(file, status) = @by_file.fetch(file, []).select { |mutant| mutant.status == status }
  end
end
