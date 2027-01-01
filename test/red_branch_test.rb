# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/red_branch"

# Whether a branch is red (tasks/red_branch.rb), with a stand-in for
# GitHub's API.
class RedBranchTest < Minitest::Test
  # GitHub's answer for the branch's finished runs, newest first, or none.
  GitHub = Data.define(:runs) do
    def get(_path, **) = runs ? { "workflow_runs" => runs } : raise(IOError, "GitHub's API answered 502")
  end

  def test_the_newest_finished_run_says_whether_a_branch_is_red
    assert_nil reason([a_run("success"), a_run("failure")])
    assert_equal "https://example.com/7, the newest finished run of trunk, ended as failure", reason([a_run("failure"), a_run("success")])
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

  def test_a_branch_may_be_red_when_nothing_says_otherwise
    assert_equal "none of the newest runs of trunk says whether it is red", reason([a_run("cancelled")])
    assert_equal "whether trunk is red can't be told: GitHub's API answered 502 (IOError)", reason(nil)
  end

  private def reason(runs) = RedBranch.new(github: GitHub.new(runs:), branch: "trunk").reason

  private def a_run(conclusion, event: "push", attempt: 1)
    { "conclusion" => conclusion, "event" => event, "run_attempt" => attempt, "html_url" => "https://example.com/7" }
  end
end
