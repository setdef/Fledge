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

  # One file that takes more than a process's share would set the floor
  # for every number of processes (issue 307, requirement 31).
  def test_a_file_longer_than_a_process_s_share_is_split_into_its_tests
    tests = { "big" => %w[Big#test_a Big#test_b Big#test_c Big#test_d], "small" => %w[Small#test_a Small#test_b] }
    units = ParallelRuns.units(%w[big small other], { "big" => 8.0, "small" => 2.0, "other" => 2.0 }, 3, tests)

    assert_equal({ "big Big#test_a" => 2.0, "big Big#test_b" => 2.0, "big Big#test_c" => 2.0, "big Big#test_d" => 2.0, "small" => 2.0, "other" => 2.0 }, units)
    assert_equal 3, ParallelRuns.balance(units.keys, units, 3).size
  end

  def test_a_long_file_whose_tests_are_not_known_stays_whole
    assert_equal({ "big" => 8.0, "small" => 2.0 }, ParallelRuns.units(%w[big small], { "big" => 8.0, "small" => 2.0 }, 2, { "big" => [] }))
  end

  def test_a_process_with_some_of_a_file_s_tests_leaves_out_the_others
    tests = { "test/big_test.rb" => %w[BigTest#test_a BigTest#test_b BigTest#test_c], "test/small_test.rb" => %w[SmallTest#test_a] }
    command = ParallelRuns.test_command(["test/big_test.rb BigTest#test_b", "test/small_test.rb"], %w[--verbose], tests)

    assert_equal "require 'minitest/autorun'; require './test/big_test.rb'; require './test/small_test.rb'", command[4]
    assert_equal ["--", "--verbose", "--exclude", "/\\A(?:BigTest\\#test_a|BigTest\\#test_c)\\z/"], command.last(4)
  end

  def test_a_file_s_tests_are_its_one_test_class_s_test_methods
    text = "class BigTest < Minitest::Test\n  def setup; end\n\n  def test_a = nil\n  def test_b\n  end\nend\n"

    assert_equal %w[BigTest#test_a BigTest#test_b], ParallelRuns.test_names(text)
    assert_empty ParallelRuns.test_names("#{text}class OtherTest < Minitest::Test\n  def test_c = nil\nend\n")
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
