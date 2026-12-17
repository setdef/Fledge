# frozen_string_literal: true

require "minitest"
require_relative "skip_line"

# A Minitest plugin that lists, at the end of a run, each test file that
# skipped tests, how many, and why. Minitest's own summary says only how
# many tests skipped, and --show-skips prints a paragraph for every one,
# headed by the line of the helper that skipped it instead of the test's
# file. test/test_helper.rb loads it when FLEDGE_SKIP_SUMMARY is set, as
# the fast check before a push sets it (tasks/integration_check.rb).
module Minitest
  # The reporter the plugin adds.
  class SkipSummary < AbstractReporter
    # A reporter that prints on +io+.
    def initialize(io)
      super()
      @io = io
      @runs = Hash.new(0)
      @skips = Hash.new(0)
    end

    # Counts +result+ for its test file, and its message when it skipped.
    def record(result)
      file = result.source_location.first.delete_prefix("#{Dir.pwd}/")
      @runs[file] += 1
      @skips[[file, result.failure.message]] += 1 if result.skipped?
    end

    # Prints a line for each file and message of a skip.
    def report
      @skips.each do |(file, message), count|
        @io.puts SkipLine.new(file:, skipped: count, tests: @runs.fetch(file), message:)
      end
    end
  end

  # Minitest calls this for the plugin named skip_summary.
  def self.plugin_skip_summary_init(options)
    reporter << SkipSummary.new(options[:io])
  end

  register_plugin "skip_summary"
end
