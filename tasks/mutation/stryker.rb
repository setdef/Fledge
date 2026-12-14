# frozen_string_literal: true

require "fileutils"
require "rbconfig"
require "rubygems/package"
require "yaml"
require_relative "../download_cache"
require_relative "../process_tree"
require_relative "report"

module Mutation
  # Stryker (for Ruby) at the release runtime/sources.yml pins (stryker):
  # its gem, which only GitHub's releases publish, downloaded into the
  # download cache by its SHA-256, unpacked under tmp/stryker, and run
  # from there with the Ruby that runs this, so that no gem is installed
  # and no process finds a Stryker of the computer's own.
  class Stryker
    # Where a run's JSON report lands, in the project's root.
    REPORT = File.join("reports", "mutation", "mutation.json")

    # The pin of the repository at +root+.
    def self.pinned(root, **)
      new(root:, pin: YAML.safe_load_file(File.join(root, "runtime", "sources.yml")).fetch("stryker"), **)
    end

    # The release +pin+ names (its version, url, and sha256), run in the
    # repository at +root+. +downloads+ fetches a file by its URL and
    # SHA-256 (a DownloadCache); +runner+ runs a command in a folder and
    # answers whether it passed; +ruby+ runs Stryker.
    def initialize(root:, pin:, downloads: DownloadCache.new, runner: method(:run), ruby: RbConfig.ruby)
      @root = root
      @pin = pin
      @downloads = downloads
      @runner = runner
      @ruby = ruby
    end

    # The pinned version.
    def version = @pin.fetch("version")

    # The folder the gem is unpacked into, which holds the files of the
    # release with this SHA-256, so that a pin that moves unpacks anew.
    # Downloads and unpacks the gem when the folder isn't there.
    def unpacked
      folder = File.join(@root, "tmp", "stryker", @pin.fetch("sha256")[0, 12])
      return folder if File.file?(File.join(folder, "exe", "stryker"))

      gem_file = begin
        @downloads.fetch(@pin.fetch("url"), @pin.fetch("sha256"))
      rescue Fledge::Error => e
        raise Error, e.message
      end
      FileUtils.rm_rf(folder)
      Gem::Package.new(gem_file).extract_files(folder)
      folder
    end

    # The command that runs Stryker over +files+ (paths of lib/, which
    # it mutates) against +tests+ (the test files), with +concurrency+ runs
    # at once when given. The report is JSON, and the progress goes to
    # standard error.
    def command(files, tests:, concurrency: nil)
      folder = unpacked
      arguments = ["--mutate", files.join(","), "--minitest.test-files", tests.join(","), "--reporters", "json,progress"]
      arguments.push("--concurrency", concurrency.to_s) if concurrency
      [@ruby, "-I", File.join(folder, "lib"), File.join(folder, "exe", "stryker"), "run", *arguments]
    end

    # Runs Stryker as #command says, and copies its JSON report to +out+,
    # which it answers. Raises Error when Stryker stops or leaves none.
    def call(files, tests:, out:, concurrency: nil)
      report = File.join(@root, REPORT)
      FileUtils.rm_f(report)
      raise Error, "Stryker (for Ruby) stopped before it finished, and its output is above" unless @runner.call(command(files, tests:, concurrency:), chdir: @root)
      raise Error, "Stryker (for Ruby) finished and left no #{REPORT.tr(File::SEPARATOR, '/')}" unless File.file?(report)

      FileUtils.mkdir_p(File.dirname(out))
      FileUtils.cp(report, out)
      out
    end

    # Runs +command+ in +chdir+, ending it and everything it started
    # when an exception such as Ctrl-C stops this.
    def run(command, chdir:)
      ProcessTree.run(*command, chdir:)
    end
  end
end
