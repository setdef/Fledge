# frozen_string_literal: true

require_relative "test_helper"
require "yaml"
require_relative "../tasks/covering_run"

# Which runs of ci.yml leave their checks to another (tasks/covering_run.rb),
# with a stand-in for GitHub's API. 0.2.0 is the newest version that Cutter
# made, and run 7 made it. Run 9 began after that, and looks for one that
# covers it, unless a test says otherwise.
class CoveringRunTest < Minitest::Test
  MADE = "a" * 40
  HEAD = "b" * 40
  BOT = "41898282+github-actions[bot]@users.noreply.github.com"
  RELEASE = "chore: release v0.2.0\n\nhttps://github.com/setdef/Fledge/actions/runs/7 made this commit."
  EARLIER = "chore: release v0.1.0\n\nhttps://github.com/setdef/Fledge/actions/runs/5 made this commit."
  MOVE = "chore: move a pin"

  # GitHub's answers by path and query, so that a request for anything else
  # raises. +going+ is run 7, +place+ how the run's commit stands to Cutter's,
  # +ended+ the conclusion of the branch's newest finished run, +messages+
  # those of the bot's commits, newest first, and +pushed+ the runs that
  # pushes to the branch started.
  class GitHub
    def initialize(going: {}, place: "behind", ended: "success", messages: [RELEASE, EARLIER], pushed: [])
      made = { "status" => "in_progress", "head_branch" => "trunk", "html_url" => "https://example.com/7" }.merge(going)
      commits = messages.map { |message| { "sha" => (message == RELEASE) ? MADE : "c" * 40, "commit" => { "message" => message } } }
      finished = { "event" => "push", "conclusion" => ended, "run_attempt" => 1, "html_url" => "https://example.com/6" }
      @answers = {
        ["commits", { sha: "trunk", author: BOT, per_page: 50 }] => commits,
        ["actions/runs/7", {}] => made,
        ["compare/#{MADE}...#{HEAD}", { per_page: 1, page: 2 }] => { "status" => place },
        ["actions/workflows/ci.yml/runs", { branch: "trunk", event: "push", per_page: 50 }] => { "workflow_runs" => pushed },
        ["actions/workflows/ci.yml/runs", { branch: "trunk", status: "completed", per_page: 50 }] => { "workflow_runs" => [finished] },
      }
    end

    def get(path, **query) = @answers.fetch([path, query])
  end

  # Both runs hold one commit, and the one that made the version checks it,
  # whichever of the two a push started.
  def test_the_run_that_made_a_version_covers_the_commits_in_it
    %w[push workflow_dispatch].product(%w[behind identical]).each do |event, place|
      assert_equal CoveringRun::Covered.new(runs: [9], why: "This run is canceled before it checks anything: https://example.com/7 checks v0.2.0, which has this run's commit in it."), own(event:, place:)
    end
  end

  def test_a_commit_that_came_after_the_version_is_checked_by_its_own_run
    assert_nil own(place: "ahead")
    assert_nil own(place: "diverged")
  end

  # The same bot commits the moves of pins and the licensing record.
  def test_what_else_the_bot_commits_hides_no_version
    refute_nil own(messages: [MOVE, RELEASE, EARLIER])
  end

  def test_a_branch_where_cutter_made_no_version_has_no_covering_run
    assert_nil own(messages: [MOVE, "chore: record v0.1.1 in the changelog", "chore: release v0.2.0"])
    assert_nil own(messages: [])
  end

  def test_only_a_run_that_goes_on_for_the_same_branch_covers_another
    [{ "status" => "completed" }, { "head_branch" => "release/0.1" }].each { |going| assert_nil own(going:) }
    refute_nil own(going: { "status" => "queued" })
  end

  # The version has the commit, whatever turned the branch red, but the build
  # cop may judge the commit by a run that it started.
  def test_on_a_red_branch_only_a_run_that_was_started_there_does_its_checks_all_the_same
    assert_nil own(event: "workflow_dispatch", ended: "failure")
    refute_nil own(event: "push", ended: "failure")
  end

  # A push's run checks a commit that came after a version, and the next
  # version can have that commit in it before the run ends.
  def test_the_run_that_makes_a_version_covers_the_runs_of_pushes_that_check_commits_in_it
    %w[in_progress pending].each { |status| assert_equal [8], others(a_push("status" => status)).runs }
    assert_equal "This run checks v0.2.0, which has the commits of these runs in it, so they are canceled: https://example.com/8, https://example.com/6.", others(a_push, a_push("id" => 6, "html_url" => "https://example.com/6")).why
    assert_nil others(a_push, place: "ahead")
  end

  # The run that made the version before this one may still be publishing it.
  def test_a_run_that_made_a_version_is_never_covered
    assert_nil others(a_push("id" => 5))
    assert_nil others(a_push("id" => 7))
  end

  # The build cop runs the failed jobs of a run again, and judges by them.
  def test_a_run_that_ended_or_runs_again_is_not_covered
    assert_nil others(a_push("status" => "completed"), a_push("run_attempt" => 2))
  end

  def test_only_the_run_that_made_the_newest_version_covers_others
    assert_nil covered(run: 9, place: "ahead", pushed: [a_push])
    assert_nil covered(run: 5, going: { "status" => "completed" }, pushed: [a_push])
  end

  # A person who runs a canceled run again means it to check.
  def test_only_a_first_attempt_looks_for_what_covers_it_or_what_it_covers
    look = step("covering")

    assert_equal "github.run_attempt == '1' && github.event_name != 'pull_request'", look.fetch("if")
    assert_equal "ruby tasks/covering_run.rb", look.fetch("run")
  end

  # A canceled run counts as neither a pass nor a failure, to the plan and to
  # Cutter. One that ended green with its checks left out would count as a pass.
  def test_a_covered_run_is_canceled_before_it_plans_and_does_its_checks_when_it_cannot_be
    steps = plan.fetch("steps")
    cancel = steps.index { |step| step["run"].to_s.include?("gh run cancel") }

    assert_equal "steps.covering.outputs.cancel != ''", steps.fetch(cancel).fetch("if")
    assert steps.fetch(cancel).fetch("continue-on-error")
    assert_operator cancel, :<, steps.index(step("plan"))
    assert_equal "write", plan.dig("permissions", "actions")
  end

  # What is canceled by the plan job of run 9, and by that of run 7.
  private def own(**) = covered(run: 9, **)

  private def others(*pushed, **) = covered(run: 7, pushed:, **)

  private def covered(run:, event: "push", **)
    CoveringRun.new(github: GitHub.new(**), run:, event:, branch: "trunk", commit: HEAD).covered
  end

  private def a_push(fields = {})
    { "id" => 8, "status" => "in_progress", "run_attempt" => 1, "head_sha" => HEAD, "html_url" => "https://example.com/8" }.merge(fields)
  end

  private def plan = YAML.safe_load_file(File.expand_path("../.github/workflows/ci.yml", __dir__), aliases: true).dig("jobs", "plan")

  private def step(id) = plan.fetch("steps").find { |step| step["id"] == id }
end
