# frozen_string_literal: true

require_relative "test_helper"
require "stringio"
require "timeout"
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

  def test_each_group_of_files_is_a_job_named_by_its_place_among_them
    files = %w[test/parallel_runs_test.rb test/check_steps_test.rb test/test_durations_test.rb]
    jobs = ParallelRuns.test_jobs(files, { files[0] => 2.0, files[1] => 1.0, files[2] => 1.0 }, 2, %w[--verbose], root: File.expand_path("..", __dir__))

    assert_equal ["tests 1 of 2", "tests 2 of 2"], jobs.map(&:name)
    assert_equal ParallelRuns.test_command([files[0]], %w[--verbose]), jobs.first.command
    assert_includes jobs.last.command[4], "test/check_steps_test.rb"
    assert_includes jobs.last.command[4], "test/test_durations_test.rb"
  end

  def test_a_platform_s_seconds_are_its_own_in_the_durations_file_and_none_when_it_has_none
    Dir.mktmpdir do |dir|
      path = File.join(dir, "durations.yml")
      File.write(path, YAML.dump("x64-mingw-ucrt" => { "test/a_test.rb" => 1.5 }))

      assert_equal({ "test/a_test.rb" => 1.5 }, ParallelRuns.durations("x64-mingw-ucrt", path))
      assert_empty ParallelRuns.durations("arm64-darwin", path)
      assert_empty ParallelRuns.durations("x64-mingw-ucrt", File.join(dir, "missing.yml"))
    end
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

  def job(name, *command) = ParallelRuns::Job.new(name:, command:)

  # Two lanes make progress only if they run at once: each job waits for
  # the other lane's, so that one lane after the other would never end.
  def test_lanes_run_at_the_same_time_and_a_lane_s_jobs_one_after_another
    ran = Queue.new
    gate = Queue.new
    runner = lambda do |command|
      ran << command.first
      gate.pop if command.first == "slow"
      gate << :go if command.first == "other"
      ["", true]
    end
    runs = ParallelRuns.new(processes: 2, out: StringIO.new, runner:)
    results = Timeout.timeout(10) { runs.run_lanes([[job("a", "slow"), job("b", "after")], [job("c", "other")]]) }

    assert_equal %w[a b c], results.map { |result| result.job.name }
    order = Array.new(ran.size) { ran.pop }

    assert_operator order.index("slow"), :<, order.index("after")
  end

  def test_a_job_that_fails_leaves_the_rest_of_its_lane_and_every_other_lane_to_run
    out = StringIO.new
    runner = -> (command) { ["ran #{command.first}\n", command.first != "bad"] }
    runs = ParallelRuns.new(processes: 2, out:, runner:, grouped: false)
    results = runs.run_lanes([[job("one", "bad"), job("two", "good")], [job("three", "good")]])

    assert_equal [false, true, true], results.map(&:passed)
    assert_match(/^== one: FAILED in \ds\nran bad$/, out.string)
    assert_match(/^== two: passed in \ds\nran good$/, out.string)
    refute_includes out.string, "::group::"
  end

  def test_an_exception_while_the_lanes_run_ends_them_and_goes_on
    started = Queue.new
    runner = lambda do |_command|
      started << :started
      sleep
    end
    runs = ParallelRuns.new(processes: 2, out: StringIO.new, runner:)
    caller_thread = Thread.new do
      runs.run_lanes([[job("a", "x")], [job("b", "x")]])
    rescue Interrupt => e
      e
    end
    2.times { started.pop }
    caller_thread.raise(Interrupt)

    assert_instance_of Interrupt, caller_thread.value
  end

  # Runs with a clock that the limit's own waiting moves on by a second at
  # a time, so that no test waits for a real limit, and a command that never
  # ends is one that sleeps.
  def limited(out: StringIO.new, ran: Queue.new)
    now = 0
    runner = lambda do |command|
      ran << command.first
      sleep if command.first == "hang"
      ["ran #{command.first}\n", command.first != "bad"]
    end
    pause = lambda do
      sleep 0.01
      now += 1
    end
    ParallelRuns.new(processes: 2, out:, runner:, grouped: false, clock: -> { now }, pause:)
  end

  def test_jobs_that_end_within_the_limit_all_have_results_and_none_is_left
    results, unfinished = limited.run_within(40, [job("lint", "good"), job("a", "bad"), job("b", "good")])

    assert_equal %w[lint a b], results.map { |result| result.job.name }
    assert_equal [true, false, true], results.map(&:passed)
    assert_empty unfinished
  end

  def test_at_the_limit_what_still_runs_is_ended_and_no_other_job_starts
    ran = Queue.new
    results, unfinished = Timeout.timeout(10) do
      limited(ran:).run_within(40, [job("quick", "good"), job("steep", "hang"), job("slow", "hang"), job("last", "never")])
    end

    assert_equal %w[quick], results.map { |result| result.job.name }
    assert_equal %w[steep slow last], unfinished.map(&:name)
    assert_equal %w[good hang hang], Array.new(ran.size) { ran.pop }.sort
  end

  def test_a_job_that_failed_before_the_limit_stays_failed
    results, unfinished = limited.run_within(40, [job("a", "bad"), job("steep", "hang")])

    assert_equal [false], results.map(&:passed)
    assert_equal %w[steep], unfinished.map(&:name)
  end

  def test_a_quiet_job_prints_its_output_only_when_it_fails
    out = StringIO.new
    jobs = [ParallelRuns::Job.new(name: "a", command: %w[good], quiet: true), ParallelRuns::Job.new(name: "b", command: %w[bad], quiet: true)]

    limited(out:).run_within(40, jobs)

    refute_includes out.string, "ran good"
    assert_includes out.string, "ran bad"
  end

  def test_a_command_that_cannot_start_fails_its_job_with_the_reason
    out = StringIO.new
    runs = ParallelRuns.new(processes: 1, out:, grouped: false)
    results = runs.run_lanes([[job("missing", "no-such-tool-in-fledge-check")]])

    refute results.first.passed
    assert_includes out.string, "no-such-tool-in-fledge-check: "
  end

  def test_every_alone_file_is_a_test_file
    ParallelRuns::ALONE.each { |file| assert_path_exists File.expand_path("../#{file}", __dir__) }
  end
end
