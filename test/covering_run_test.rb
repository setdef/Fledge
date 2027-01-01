# frozen_string_literal: true

require_relative "test_helper"
require "yaml"
require_relative "../tasks/covering_run"

# Which runs of ci.yml leave their checks to another (tasks/covering_run.rb),
# with a stand-in for GitHub's API. Every run here is one whose prepare job
# didn't make a version: 0.2.0 is the newest that Cutter made, and run 7 made it.
class CoveringRunTest < Minitest::Test
  MADE = "a" * 40
  HEAD = "b" * 40
  BOT = "41898282+github-actions[bot]@users.noreply.github.com"
  RELEASE = "chore: release v0.2.0\n\nhttps://github.com/setdef/Fledge/actions/runs/7 made this commit."
  EARLIER = "chore: release v0.1.0\n\nhttps://github.com/setdef/Fledge/actions/runs/5 made this commit."
  MOVE = "chore: move a pin"

  # GitHub's answers by path and query, so that a request for anything else
  # raises. +going+ is run 7, +place+ how the run's commit stands to Cutter's,
  # +ended+ the conclusion of the branch's newest finished run, and +messages+
  # those of the bot's commits, newest first.
  class GitHub
    def initialize(going: {}, place: "behind", ended: "success", messages: [RELEASE, EARLIER])
      made = { "status" => "in_progress", "head_branch" => "trunk", "html_url" => "https://example.com/7" }.merge(going)
      commits = messages.map { |message| { "sha" => (message == RELEASE) ? MADE : "c" * 40, "commit" => { "message" => message } } }
      finished = { "event" => "push", "conclusion" => ended, "run_attempt" => 1, "html_url" => "https://example.com/6" }
      @answers = {
        ["commits", { sha: "trunk", author: BOT, per_page: 50 }] => commits,
        ["actions/runs/7", {}] => made,
        ["compare/#{MADE}...#{HEAD}", { per_page: 1, page: 2 }] => { "status" => place },
        ["actions/workflows/ci.yml/runs", { branch: "trunk", status: "completed", per_page: 50 }] => { "workflow_runs" => [finished] },
      }
    end

    def get(path, **query) = @answers.fetch([path, query])
  end

  # Both runs hold one commit, and the one that made the version checks it,
  # whichever of the two a push started.
  def test_the_run_that_made_a_version_covers_the_commits_in_it
    %w[push workflow_dispatch].product(%w[behind identical]).each do |event, place|
      assert_equal "https://example.com/7 checks v0.2.0, which has this run's commit in it", reason(event:, place:)
    end
  end

  def test_a_commit_that_came_after_the_version_is_checked_by_its_own_run
    assert_nil reason(place: "ahead")
    assert_nil reason(place: "diverged")
  end

  # The same bot commits the moves of pins and the licensing record.
  def test_what_else_the_bot_commits_hides_no_version
    refute_nil reason(messages: [MOVE, RELEASE, EARLIER])
  end

  def test_a_branch_where_cutter_made_no_version_has_no_covering_run
    assert_nil reason(messages: [MOVE, "chore: record v0.1.1 in the changelog", "chore: release v0.2.0"])
    assert_nil reason(messages: [])
  end

  def test_only_a_run_that_goes_on_for_the_same_branch_covers_another
    [{ "status" => "completed" }, { "head_branch" => "release/0.1" }].each { |going| assert_nil reason(going:) }
    refute_nil reason(going: { "status" => "queued" })
  end

  # The version has the commit, whatever turned the branch red, but the build
  # cop may judge the commit by a run that it started.
  def test_on_a_red_branch_only_a_run_that_was_started_there_does_its_checks_all_the_same
    assert_nil reason(event: "workflow_dispatch", ended: "failure")
    refute_nil reason(event: "push", ended: "failure")
  end

  # A version of its own makes a run the one that covers others, and a person
  # who runs a canceled run again means it to check.
  def test_only_a_first_attempt_that_releases_nothing_looks_for_a_covering_run
    look = step("covering")

    assert_equal "needs.prepare.outputs.version == '' && github.run_attempt == '1' && github.event_name != 'pull_request'", look.fetch("if")
    assert_equal "ruby tasks/covering_run.rb", look.fetch("run")
  end

  # A canceled run counts as neither a pass nor a failure, to the plan and to
  # Cutter. One that ended green with its checks left out would count as a pass.
  def test_a_covered_run_is_canceled_before_it_plans_and_does_its_checks_when_it_cannot_be
    steps = plan.fetch("steps")
    cancel = steps.index { |step| step["run"].to_s.include?("gh run cancel") }

    assert_equal "steps.covering.outputs.covered == 'true'", steps.fetch(cancel).fetch("if")
    assert steps.fetch(cancel).fetch("continue-on-error")
    assert_operator cancel, :<, steps.index(step("plan"))
    assert_equal "write", plan.dig("permissions", "actions")
  end

  private def reason(event: "push", **)
    CoveringRun.new(github: GitHub.new(**), event:, branch: "trunk", commit: HEAD).reason
  end

  private def plan = YAML.safe_load_file(File.expand_path("../.github/workflows/ci.yml", __dir__), aliases: true).dig("jobs", "plan")

  private def step(id) = plan.fetch("steps").find { |step| step["id"] == id }
end
