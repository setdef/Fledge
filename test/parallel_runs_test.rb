# frozen_string_literal: true

require_relative "test_helper"
require "stringio"
require_relative "../tasks/parallel_runs"

# How a leg splits its tests and builds across processes
# (tasks/parallel_runs.rb), with a stand-in for running each one.
class ParallelRunsTest < Minitest::Test
  def test_the_longest_file_goes_first_each_into_the_group_with_the_fewest_seconds
    seconds = { "a" => 10.0, "b" => 6.0, "c" => 5.0, "d" => 4.0 }

    assert_equal [%w[a], %w[b], %w[c d]], ParallelRuns.balance(%w[a b c d], seconds, 3)
  end

  def test_a_file_with_no_seconds_counts_as_the_median_and_no_group_is_empty
    assert_equal [%w[b a], %w[new]], ParallelRuns.balance(%w[a b new], { "a" => 1.0, "b" => 3.0 }, 2)
    assert_equal [%w[a]], ParallelRuns.balance(%w[a], {}, 4)
  end

  def test_a_group_runs_in_one_ruby_as_minitests_task_runs_it
    command = ParallelRuns.test_command(%w[test/a_test.rb], %w[--verbose])

    assert_equal [RbConfig.ruby, "-w", "-I#{%w[lib test .].join(File::PATH_SEPARATOR)}", "-e"], command.first(4)
    assert_equal "require 'minitest/autorun'; require './test/a_test.rb'", command[4]
    assert_equal ["--", "--verbose"], command.last(2)
  end

  def test_each_output_is_printed_whole_and_a_failure_is_named
    out = StringIO.new
    runner = -> (command) { ["ran #{command.join(' ')}\n", command.first != "bad"] }
    runs = ParallelRuns.new(processes: 2, out:, runner:)
    results = runs.run([ParallelRuns::Job.new(name: "one", command: %w[good]), ParallelRuns::Job.new(name: "two", command: %w[bad])])

    assert_equal %w[one two], results.map { |result| result.job.name }
    refute runs.passed?(results)
    assert_includes out.string, "::group::two: FAILED in"
    assert_includes out.string, "ran bad\n"
    assert_includes out.string, "Failed: two"
  end

  def test_every_alone_file_is_a_test_file
    ParallelRuns::ALONE.each { |file| assert_path_exists File.expand_path("../#{file}", __dir__) }
  end
end
