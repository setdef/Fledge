# frozen_string_literal: true

require "yaml"
require_relative "report"

module Mutation
  # What the repository records of each file of lib/ that has changes no
  # test runs or that every test passes (test/mutation_record.yml): its
  # Counts. A file that the record lacks is at zero of both. Only the task
  # writes the file, from a run (Mutation::Check), so it has one
  # format, which #to_s writes and the test of the record holds the file to.
  class Record
    # Where the record is, from the repository's root.
    PATH = "test/mutation_record.yml"

    # The lines that start the file.
    HEADER = <<~TEXT
      # Written by tasks/mutation.rb (rake mutation:record) from the reports of
      # Stryker (for Ruby), and by nothing else. For each file of lib/ that has
      # any, the changes to it that no test runs (uncovered) and that every
      # test passes (survived). A file that is not here has neither. A check
      # fails when a file has more of either than it records, and when it
      # has fewer, so that each push that improves a file records it.
    TEXT

    # The record in the file at +path+. Raises Error, saying how to make it,
    # when there is none.
    def self.read(path)
      File.file?(path) or raise Error, "no #{path}: the first record comes from a run over all of lib/ (docs/contributors/design/project-tools.md, \"Mutation testing\")"
      parse(File.read(path), from: path)
    end

    # The record in +text+, which came from +from+.
    def self.parse(text, from: "the record")
      entries = YAML.safe_load(text) || {}
      raise Error, "#{from} holds no counts of uncovered and survived changes for each file: it is no mapping" unless entries.is_a?(Hash)

      new(entries.to_h { |file, found| [file, counts(file, found, from)] })
    end

    # The Counts +found+ is for +file+.
    def self.counts(file, found, from)
      valid = found.is_a?(Hash) && found.keys.sort == %w[survived uncovered] && found.values.all? { |count| count.is_a?(Integer) && count >= 0 }
      raise Error, "#{from} holds no counts of uncovered and survived changes for each file: #{file} has #{found.inspect}" unless valid

      Counts.new(uncovered: found.fetch("uncovered"), survived: found.fetch("survived"))
    end
    private_class_method :counts

    # A record of +by_file+, the Counts of each file; a file at zero is
    # left out.
    def initialize(by_file)
      @by_file = by_file.reject { |_, found| found.zero? }
    end

    # The files that have any, sorted.
    def files = @by_file.keys.sort

    # The Counts of +file+, which are zero for a file the record lacks.
    def counts(file) = @by_file.fetch(file, Counts.zero)

    # The Counts of each file, by file.
    def to_h = @by_file.sort.to_h

    # This record with the Counts in +changed+ in place of its own for
    # their files, and without the files in +dropped+.
    def with(changed, dropped: [])
      self.class.new(@by_file.except(*dropped).merge(changed))
    end

    # The text of the file, in the one format it has.
    def to_s
      HEADER + to_h.map { |file, found| "#{file}: {uncovered: #{found.uncovered}, survived: #{found.survived}}\n" }.join
    end

    def ==(other) = other.is_a?(self.class) && to_h == other.to_h
  end
end
