# frozen_string_literal: true

require_relative "test_helper"
require "yaml"
require_relative "../tasks/covering_run"

# Which runs of ci.yml leave their checks to another (tasks/covering_run.rb),
# with stand-ins for GitHub's API and git. Every run here is one whose
# prepare job made no version: 0.2.0 is the newest that Cutter made, and run
# 7 made it.
class CoveringRunTest < Minitest::Test
  MADE = "a" * 40
  HEAD = "b" * 40
  DATED = "## [Unreleased]\n\n## [0.2.0] - 2027-01-01\n\n### Fixed\n\n- A fault.\n"
  ADDED = DATED.sub("## [Unreleased]\n", "## [Unreleased]\n\n### Fixed\n\n- A later fault.\n")

  # GitHub's answers by path. +going+ is run 7, +place+ how the run's commit
  # stands to Cutter's, +later+ the messages of the commits between the two,
  # +ended+ the conclusion of the branch's newest finished run.
  class GitHub
    def initialize(going: {}, place: "behind", later: [], tags: [], ended: "success", message: nil, encoding: "base64")
      @going = { "status" => "in_progress", "run_attempt" => 1, "head_branch" => "trunk", "html_url" => "https://example.com/7" }.merge(going)
      @place = place
      @later = later
      @tags = tags
      @ended = ended
      @encoding = encoding
      @message = message || "chore: release v0.2.0\n\nhttps://github.com/setdef/Fledge/actions/runs/7 made this commit."
    end

    def get(path, **)
      {
        "commits" => [{ "sha" => MADE, "commit" => { "message" => @message } }],
        "actions/runs/7" => @going,
        "compare/#{MADE}...#{HEAD}" => { "status" => @place, "commits" => @later.map { |message| { "commit" => { "message" => message } } } },
        "contents/CHANGELOG.md" => { "encoding" => @encoding, "content" => [DATED].pack("m") },
        "git/matching-refs/tags/v0.2.0" => @tags.map { |tag| { "ref" => "refs/tags/#{tag}" } },
        "actions/workflows/ci.yml/runs" => { "workflow_runs" => [{ "event" => "push", "conclusion" => @ended, "run_attempt" => 1, "html_url" => "https://example.com/6" }] },
      }.fetch(path)
    end
  end

  # Both runs hold one commit, and the one that made the version checks it,
  # whichever of the two began first.
  def test_the_run_that_made_a_version_covers_the_commits_in_it
    %w[behind identical].each do |place|
      assert_equal "https://example.com/7 checks v0.2.0, which has this run's commit in it", reason(place:)
    end
  end

  # Cutter starts a run for what the changelog lists once the version is out.
  def test_what_waits_for_a_version_to_come_out_is_left_to_the_run_that_cutter_starts_then
    assert_equal "https://example.com/7 checks v0.2.0, and Cutter starts a run once that is out, to release what this run's commit lists in the changelog", reason(place: "ahead", changelog: ADDED)
  end

  # No run follows by itself for a commit that Cutter wouldn't release.
  def test_a_commit_that_lists_nothing_new_is_checked_by_its_own_run
    assert_nil reason(place: "ahead", changelog: DATED)
  end

  # A rebase can leave an entry under Unreleased that the version has.
  def test_an_entry_that_the_version_has_too_is_nothing_new
    assert_nil reason(place: "ahead", changelog: DATED.sub("## [Unreleased]\n", "## [Unreleased]\n\n### Fixed\n\n- A fault.\n"))
  end

  def test_a_changelog_too_large_for_githubs_answer_is_no_empty_one
    error = assert_raises(RuntimeError) { reason(place: "ahead", changelog: ADDED, encoding: "none") }

    assert_includes error.message, "no text for CHANGELOG.md"
  end

  # Cutter looks for what waits once, after it makes the tag.
  def test_a_commit_pushed_when_the_version_is_out_is_checked_by_its_own_run
    assert_nil reason(place: "ahead", changelog: ADDED, tags: %w[v0.2.0])
    refute_nil reason(place: "ahead", changelog: ADDED, tags: %w[v0.2.0-rc.1])
  end

  # The cop starts a run once it has taken a version back.
  def test_a_commit_after_the_version_was_taken_back_is_checked_by_its_own_run
    assert_nil reason(place: "ahead", changelog: ADDED, later: ["revert: chore: release v0.2.0\n\nThis reverts commit #{MADE}.\n"])
    refute_nil reason(place: "ahead", changelog: ADDED, later: ["revert: another\n\nThis reverts commit #{HEAD}.\n"])
  end

  def test_a_commit_that_shares_no_line_of_history_with_the_version_is_checked_by_its_own_run
    assert_nil reason(place: "diverged", changelog: ADDED)
  end

  # It may be over, have failed once, or be another branch's.
  def test_only_a_first_attempt_that_goes_on_for_the_same_branch_covers_a_run
    [{ "status" => "completed" }, { "run_attempt" => 2 }, { "head_branch" => "release/0.1" }].each { |going| assert_nil reason(going:) }
    refute_nil reason(going: { "status" => "queued" })
  end

  # The run may have the repair, or be one by which the cop judges a commit.
  def test_every_run_on_a_red_branch_does_its_checks
    assert_nil reason(ended: "failure")
  end

  # A person waits for that commit's run before tagging it.
  def test_the_run_of_a_commit_that_a_person_will_tag_does_its_checks
    assert_nil reason(subject: "chore: release 1.0.0")
  end

  def test_a_branch_where_cutter_made_no_version_has_no_covering_run
    assert_nil reason(message: "chore: record v0.1.1 in the changelog")
    assert_nil reason(message: "chore: release v0.2.0")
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

  private def reason(changelog: DATED, subject: "fix: a fault", **)
    git = lambda do |*arguments|
      {
        %w[rev-parse HEAD] => "#{HEAD}\n",
        %w[log -1 --format=%s] => "#{subject}\n",
        %w[show HEAD:CHANGELOG.md] => changelog,
      }.fetch(arguments)
    end
    CoveringRun.new(github: GitHub.new(**), git:, branch: "trunk").reason
  end

  private def plan = YAML.safe_load_file(File.expand_path("../.github/workflows/ci.yml", __dir__), aliases: true).dig("jobs", "plan")

  private def step(id) = plan.fetch("steps").find { |step| step["id"] == id }
end
