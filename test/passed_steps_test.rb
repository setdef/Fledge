# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/passed_steps"

# Which earlier run a check passed in, and a wait for another leg's
# artifact (tasks/passed_steps.rb), with a stand-in for GitHub's API.
class PassedStepsTest < Minitest::Test
  # Answers each path with the next of its answers, and records each ask.
  class GitHub
    attr_reader :asked

    def initialize(answers) = (@answers = answers) && (@asked = [])

    def get(path, **query)
      @asked << [path, query]
      answers = @answers.fetch(path)
      (answers.size > 1) ? answers.shift : answers.first
    end

    def all(path, key, **query)
      get(path, **query).fetch(key)
    end
  end

  # The jobs of run 5 as GitHub lists them, as they stand in run
  # 49286954815: the x86_64 Linux leg waits, the arm64 macOS one is
  # +macos+.
  def jobs(macos)
    { "jobs" => [{ "name" => "Check (x86_64 Linux)", "status" => "in_progress", "conclusion" => nil }, { "name" => "Check (arm64 macOS)" }.merge(macos)] }
  end

  RUNNING = { "status" => "in_progress", "conclusion" => nil }.freeze
  NOT_ACQUIRED = { "status" => "completed", "conclusion" => "cancelled" }.freeze
  MACOS = "Check (arm64 macOS)"

  def artifact(run, branch: "trunk", head: 1, expired: false)
    { "expired" => expired, "workflow_run" => { "id" => run, "head_branch" => branch, "repository_id" => 1, "head_repository_id" => head } }
  end

  def test_a_marker_names_the_check_and_its_digest
    assert_equal "passed-integration-x86_64-linux-abc", PassedSteps.marker("integration-x86_64-linux", "abc")
  end

  def test_only_another_run_for_trunk_of_this_repository_counts
    found = [artifact(5), artifact(6, branch: "bisect/x"), artifact(7, head: 2), artifact(8, expired: true), artifact(9)]
    github = GitHub.new("actions/artifacts" => [{ "artifacts" => found }])

    assert_equal "9", PassedSteps.new(github:, run: 5, branches: %w[trunk]).run_for("passed-x")
    assert_equal ["actions/artifacts", { name: "passed-x", per_page: 30 }], github.asked.first
  end

  # Trunk passed the same files, or an earlier fix for the older version did.
  def test_a_pass_of_any_of_the_branches_counts
    found = [artifact(6, branch: "release/1.1"), artifact(7, branch: "release/1.0"), artifact(8)]

    [[found, "7"], [found.last(1), "8"]].each do |artifacts, run|
      github = GitHub.new("actions/artifacts" => [{ "artifacts" => artifacts }])

      assert_equal run, PassedSteps.new(github:, run: 5, branches: %w[release/1.0 trunk]).run_for("passed-x")
    end
  end

  def test_no_run_when_none_counts
    github = GitHub.new("actions/artifacts" => [{ "artifacts" => [artifact(6, branch: "pr")] }])

    assert_nil PassedSteps.new(github:, run: 5, branches: %w[trunk]).run_for("passed-x")
  end

  # Several legs' plans share a check, and ask GitHub for it once.
  def test_asks_github_once_for_each_name
    github = GitHub.new("actions/artifacts" => [{ "artifacts" => [] }])
    passed = PassedSteps.new(github:, run: 5, branches: %w[trunk])

    2.times { assert_nil passed.run_for("passed-x") }
    assert_equal 1, github.asked.size
  end

  def test_waits_until_this_run_lists_the_artifact
    github = GitHub.new("actions/runs/5/jobs" => [jobs(RUNNING)], "actions/runs/5/artifacts" => [{ "artifacts" => [] }, { "artifacts" => [{ "expired" => false }] }])
    naps = []
    PassedSteps.new(github:, run: 5, branches: %w[trunk], clock: -> { 0 }, nap: -> (seconds) { naps << seconds }).wait("runtime-ios", job: MACOS, limit: 60)

    assert_equal [10], naps
    assert_equal ["actions/runs/5/artifacts", { name: "runtime-ios" }], github.asked.last
  end

  def test_gives_up_after_its_limit_naming_the_artifact
    github = GitHub.new("actions/runs/5/jobs" => [jobs(RUNNING)], "actions/runs/5/artifacts" => [{ "artifacts" => [] }])
    time = 0
    passed = PassedSteps.new(github:, run: 5, branches: %w[trunk], clock: -> { time }, nap: -> (seconds) { time += seconds })
    error = assert_raises(RuntimeError) { passed.wait("runtime-ios", job: MACOS, limit: 30) }

    assert_includes error.message, "no artifact runtime-ios in run 5 after 30 seconds"
  end

  # In run 49286954815 no runner took the arm64 macOS job, and the
  # x86_64 Linux job waited for its artifact until a person cancelled it.
  def test_fails_at_once_when_the_job_that_uploads_the_artifact_ended_without_it
    github = GitHub.new("actions/runs/5/jobs" => [jobs(NOT_ACQUIRED)], "actions/runs/5/artifacts" => [{ "artifacts" => [] }])
    naps = []
    passed = PassedSteps.new(github:, run: 5, branches: %w[trunk], clock: -> { 0 }, nap: -> (seconds) { naps << seconds })
    error = assert_raises(RuntimeError) { passed.wait("runtime-arm64-darwin", job: MACOS, limit: 7200) }

    assert_empty naps
    assert_equal "A job this one waits for ended without its artifact: #{MACOS} ended as cancelled, and run 5 lists no runtime-arm64-darwin", error.message
  end

  def test_takes_the_artifact_of_a_job_that_ended_after_uploading_it
    github = GitHub.new("actions/runs/5/jobs" => [jobs("status" => "completed", "conclusion" => "success")], "actions/runs/5/artifacts" => [{ "artifacts" => [{ "expired" => false }] }])

    PassedSteps.new(github:, run: 5, branches: %w[trunk], clock: -> { 0 }, nap: -> (_) { flunk }).wait("runtime-arm64-darwin", job: MACOS, limit: 60)
  end

  # The job is read before the artifact, so an artifact it uploaded as it
  # ended is never missed: here the job has ended when it is read, and
  # the artifact appears when it is.
  def test_reads_the_job_before_the_artifact
    github = GitHub.new("actions/runs/5/jobs" => [jobs(NOT_ACQUIRED)], "actions/runs/5/artifacts" => [{ "artifacts" => [{ "expired" => false }] }])
    PassedSteps.new(github:, run: 5, branches: %w[trunk], clock: -> { 0 }).wait("runtime-arm64-darwin", job: MACOS, limit: 60)

    assert_equal %w[actions/runs/5/jobs actions/runs/5/artifacts], github.asked.map(&:first)
  end

  # A job named wrongly would otherwise be waited for until the limit.
  def test_fails_at_once_when_the_run_has_no_such_job
    github = GitHub.new("actions/runs/5/jobs" => [jobs(RUNNING)])
    error = assert_raises(RuntimeError) { PassedSteps.new(github:, run: 5, branches: %w[trunk], clock: -> { 0 }).wait("runtime-ios", job: "Check (Atari)", limit: 60) }

    assert_equal "run 5 has no job named Check (Atari)", error.message
  end

  # A run that was run again lists its jobs of every attempt unless asked for the latest.
  def test_asks_for_the_jobs_of_the_latest_attempt
    github = GitHub.new("actions/runs/5/jobs" => [jobs(RUNNING)], "actions/runs/5/artifacts" => [{ "artifacts" => [{ "expired" => false }] }])
    PassedSteps.new(github:, run: 5, branches: %w[trunk], clock: -> { 0 }).wait("runtime-ios", job: MACOS, limit: 60)

    assert_equal ["actions/runs/5/jobs", { filter: "latest" }], github.asked.first
  end
end
