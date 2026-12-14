# frozen_string_literal: true

require_relative "test_helper"
require "rubygems/package"
require_relative "../tasks/mutation"

# Stryker (for Ruby) as the pin has it, downloaded, unpacked, and run
# (tasks/mutation/stryker.rb): with a gem the test builds, a download
# cache and a runner that stand in for the real ones.
class MutationStrykerTest < Minitest::Test
  # A download cache that serves the gem of the test, and says what it
  # was asked for.
  class Downloads
    attr_reader :asked

    def initialize(path) = @path = path

    def fetch(url, sha256)
      (@asked ||= []) << [url, sha256]
      @path
    end
  end

  def setup
    @dir = Dir.mktmpdir
    @root = File.join(@dir, "project")
    FileUtils.mkdir_p(File.join(@root, "reports", "mutation"))
    @gem = build_gem
    @downloads = Downloads.new(@gem)
    @commands = []
    @runner = lambda do |command, chdir:|
      @commands << [command, chdir]
      File.write(File.join(chdir, "reports", "mutation", "mutation.json"), %({"files": {}}))
      @passed
    end
    @passed = true
  end

  def teardown = FileUtils.rm_rf(@dir)

  def build_gem
    source = File.join(@dir, "source")
    FileUtils.mkdir_p(File.join(source, "exe"))
    FileUtils.mkdir_p(File.join(source, "lib"))
    File.write(File.join(source, "exe", "stryker"), "puts 1\n")
    File.write(File.join(source, "lib", "stryker.rb"), "module Stryker; end\n")
    spec = Gem::Specification.new do |gem|
      gem.name = "stryker_for_ruby"
      gem.version = "9.9.9"
      gem.summary = "a stand-in"
      gem.authors = ["nobody"]
      gem.files = %w[exe/stryker lib/stryker.rb]
    end
    name = Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) { Dir.chdir(source) { Gem::Package.build(spec, true) } }
    File.join(source, name)
  end

  PIN = { "version" => "9.9.9", "url" => "https://example.com/stryker_for_ruby-9.9.9.gem", "sha256" => "a" * 64 }.freeze

  def stryker = Mutation::Stryker.new(root: @root, pin: PIN, downloads: @downloads, runner: @runner, ruby: "/ruby")

  def test_it_downloads_the_pinned_gem_by_its_sha256_and_unpacks_it_once_under_that_sha256
    folder = stryker.unpacked

    assert_equal [[PIN["url"], PIN["sha256"]]], @downloads.asked
    assert_equal File.join(@root, "tmp", "stryker", "a" * 12), folder
    assert_equal "puts 1\n", File.read(File.join(folder, "exe", "stryker"))
    stryker.unpacked

    assert_equal 1, @downloads.asked.size, "a gem unpacked is not downloaded again"
  end

  def test_the_command_runs_the_unpacked_executable_over_the_files_with_the_tests_given
    command = stryker.command(%w[lib/a.rb lib/b.rb], tests: %w[test/a_test.rb test/b_test.rb])
    folder = File.join(@root, "tmp", "stryker", "a" * 12)

    assert_equal [
      "/ruby",
      "-I",
      File.join(folder, "lib"),
      File.join(folder, "exe", "stryker"),
      "run",
      "--mutate",
      "lib/a.rb,lib/b.rb",
      "--minitest.test-files",
      "test/a_test.rb,test/b_test.rb",
      "--reporters",
      "json,progress",
], command
  end

  def test_the_concurrency_given_is_passed_on
    command = stryker.command(%w[lib/a.rb], tests: %w[test/a_test.rb], concurrency: 2)

    assert_equal %w[--concurrency 2], command.last(2)
  end

  def test_a_run_answers_the_report_it_copied_to_where_it_was_asked_to
    out = File.join(@dir, "kept", "report.json")

    assert_equal out, stryker.call(%w[lib/a.rb], tests: %w[test/a_test.rb], out:)
    assert_equal %({"files": {}}), File.read(out)
    assert_equal @root, @commands.first.last
    assert_equal "run", @commands.first.first[4]
  end

  def test_a_report_a_run_before_left_is_not_the_report_of_a_run_that_fails
    stale = File.join(@root, "reports", "mutation", "mutation.json")
    File.write(stale, "stale")
    @runner = lambda do |command, chdir:|
      @commands << [command, chdir]
      false
    end

    error = assert_raises(Mutation::Error) { stryker.call(%w[lib/a.rb], tests: %w[test/a_test.rb], out: File.join(@dir, "report.json")) }

    assert_equal "Stryker (for Ruby) stopped before it finished, and its output is above", error.message
    refute_path_exists stale
  end

  def test_a_run_that_leaves_no_report_is_an_error
    @runner = -> (*, **) { true }

    error = assert_raises(Mutation::Error) { stryker.call(%w[lib/a.rb], tests: %w[test/a_test.rb], out: File.join(@dir, "report.json")) }

    assert_equal "Stryker (for Ruby) finished and left no reports/mutation/mutation.json", error.message
  end

  def test_the_pinned_version_is_the_one_runtime_sources_pins
    pinned = Mutation::Stryker.pinned(File.expand_path("..", __dir__))

    assert_equal YAML.safe_load_file(File.join(__dir__, "..", "runtime", "sources.yml")).fetch("stryker").fetch("version"), pinned.version
    assert_equal "9.9.9", stryker.version
  end

  def test_a_command_is_run_in_the_folder_given_and_says_whether_it_passed
    runner = Mutation::Stryker.new(root: @root, pin: PIN)

    assert runner.run([RbConfig.ruby, "-e", "exit File.basename(Dir.pwd) == 'project' ? 0 : 1"], chdir: @root)
    refute runner.run([RbConfig.ruby, "-e", "exit 3"], chdir: @root)
  end

  def test_a_download_that_fails_is_an_error_that_says_so
    downloads = Object.new
    downloads.define_singleton_method(:fetch) { |*| raise Fledge::Error, "could not download #{PIN['url']}: 404 Not Found" }

    error = assert_raises(Mutation::Error) { Mutation::Stryker.new(root: @root, pin: PIN, downloads:).unpacked }

    assert_equal "could not download #{PIN['url']}: 404 Not Found", error.message
  end
end
