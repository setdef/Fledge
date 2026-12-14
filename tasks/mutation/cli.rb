# frozen_string_literal: true

require "optparse"
require_relative "../fast_check"
require_relative "run"
require_relative "scope"
require_relative "stryker"

module Mutation
  # The command line of tasks/mutation.rb, which rake mutation and the
  # scheduled workflow run:
  #
  #   ruby tasks/mutation.rb [OPTIONS] --changed | --all | --shard I/N | FILE...
  #
  # It covers the files of lib/ that the commits since a base and the
  # working tree change, and those whose own unit tests change
  # (--changed, with --base to name the base); or every file; or part I of
  # N parts of every file; or the files named.
  class CLI
    # What the command says of itself.
    USAGE = <<~TEXT
      usage: ruby tasks/mutation.rb [OPTIONS] (--changed | --all | --shard I/N | FILE...)
          --changed          the files of lib/ the commits and the working tree change, and those whose own unit tests change
          --base BASE        the commit the commits start from (with --changed; default: the fast check's)
          --all              every file of lib/
          --shard I/N        part I of N parts of every file of lib/
          --record           write #{Record::PATH} from the run, when no file is worse than it lists
          --concurrency N    how many runs of the tests at once (default: Stryker (for Ruby)'s)
          --out FILE         where the run's report goes (default: tmp/mutation/report.json)
          --report FILE      a report of an earlier run, in place of a run; repeat it to give several
    TEXT

    # A command line in the repository at +root+. +changed+ answers, for a
    # base (or nil), the paths the commits since it and the working tree
    # change; +stryker+ is the Stryker that runs.
    def initialize(root:, out: $stdout, err: $stderr, stryker: nil, changed: nil)
      @root = root
      @out = out
      @err = err
      @stryker = stryker
      @changed = changed || -> (base) { FastCheck.new(root:, base:).changed }
    end

    # Runs the command line +argv+ and answers the exit status: 0, 1 for
    # a verdict or a failure to give one, and 2 for a command line that
    # makes no sense.
    def call(argv)
      options = parse(argv)
      run = Run.new(root: @root, stryker: @stryker || Stryker.pinned(@root), out: @out, err: @err)
      run.call(selection(options), out: File.expand_path(options.fetch(:out), @root), record: options.fetch(:record),
        reports: options.fetch(:reports), concurrency: options[:concurrency])
    rescue OptionParser::ParseError, UsageError => e
      @err.puts "#{e.message}\n#{USAGE}"
      2
    rescue Error, FastCheck::Error => e
      @err.puts "❌ #{e.message}"
      1
    end

    private def parse(argv)
      options = { reports: [], record: false, out: File.join("tmp", "mutation", "report.json") }
      files = OptionParser.new do |parser|
        parser.on("--changed") { options[:scope] = :changed }
        parser.on("--base BASE") { |base| options[:base] = base }
        parser.on("--all") { options[:scope] = :all }
        parser.on("--shard SHARD", %r{\A\d+/\d+\z}) { |shard| options[:scope] = :shard, *shard.split("/").map(&:to_i) }
        parser.on("--record") { options[:record] = true }
        parser.on("--concurrency N", Integer) { |count| options[:concurrency] = count }
        parser.on("--out FILE") { |file| options[:out] = file }
        parser.on("--report FILE") { |file| options[:reports] << file }
      end.parse(argv)
      options.merge(files:)
    end

    private def selection(options)
      scope = Scope.new(root: @root)
      case options[:scope]
      when :changed then scope.selection(@changed.call(options[:base]))
      when :all then scope.all
      when Array then scope.shard(*options[:scope].drop(1))
      else
        raise UsageError, "name the files to try, or --changed, --all, or --shard" if options.fetch(:files).empty?

        scope.named(options.fetch(:files))
      end
    end
  end
end
