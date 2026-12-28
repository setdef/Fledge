# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/judging_run"

# Which runs of ci.yml Cutter's build cop may judge a commit by
# (tasks/judging_run.rb), with a stand-in for GitHub's API.
class JudgingRunTest < Minitest::Test
  # GitHub's answer for a branch's finished runs, newest first.
  class GitHub
    attr_reader :asked

    def initialize(runs) = @runs = runs

    def get(path, **query)
      @asked = [path, query]
      raise IOError, "GitHub's API answered 502" unless @runs

      { "workflow_runs" => @runs }
    end
  end

  def test_a_run_on_a_trial_branch_of_the_cops_judges_a_commit_whatever_ran_there
    assert_equal "the build cop tries a commit on bisect/abc", reason([a_run("success")], branch: "bisect/abc")
  end

  # The cop starts one after it took a commit back, to see whether that
  # turned the branch green.
  def test_a_run_started_on_a_red_branch_judges_a_commit
    %w[failure timed_out startup_failure].each do |conclusion|
      assert_equal "https://example.com/7, the newest finished run of trunk, ended as #{conclusion}", reason([a_run(conclusion), a_run("success")])
    end
  end

  # Cutter starts one for what waited until a version came out.
  def test_a_run_started_on_a_green_branch_judges_none
    github = GitHub.new([a_run("success"), a_run("failure")])

    assert_nil JudgingRun.new(github:, event: "workflow_dispatch", branch: "trunk").reason
    assert_equal ["actions/workflows/ci.yml/runs", { branch: "trunk", status: "completed", per_page: 50 }], github.asked
  end

  def test_a_run_that_was_canceled_says_nothing_of_the_branch
    assert_includes reason([a_run("cancelled"), a_run("failure")]), "ended as failure"
    assert_nil reason([a_run("cancelled"), a_run("skipped"), a_run("success")])
  end

  # An attempt before the one that was canceled may have failed, and the cop
  # goes by that one.
  def test_a_run_canceled_as_it_ran_again_may_have_left_the_branch_red
    assert_includes reason([a_run("cancelled", attempt: 2), a_run("success")]), "ended as cancelled"
  end

  # A fork's pull request from its own trunk is listed under that branch.
  def test_a_pull_requests_run_says_nothing_of_the_branch
    assert_includes reason([a_run("success", event: "pull_request"), a_run("failure")]), "ended as failure"
  end

  def test_a_branch_on_which_no_run_has_finished_is_not_red
    assert_nil reason([])
  end

  def test_a_run_judges_a_commit_when_nothing_says_otherwise
    assert_equal "none of the newest runs of trunk says whether it is red", reason([a_run("cancelled")])
    assert_equal "whether trunk is red can't be told: GitHub's API answered 502 (IOError)", reason(nil)
  end

  def test_a_run_of_another_event_judges_none_and_asks_nothing
    %w[push pull_request].each { |event| assert_nil reason(nil, event:) }
  end

  private def reason(runs, event: "workflow_dispatch", branch: "trunk") = JudgingRun.new(github: GitHub.new(runs), event:, branch:).reason

  private def a_run(conclusion, event: "push", attempt: 1)
    { "conclusion" => conclusion, "event" => event, "run_attempt" => attempt, "html_url" => "https://example.com/7" }
  end
end
