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
  end

  def artifact(run, branch: "trunk", head: 1, expired: false)
    { "expired" => expired, "workflow_run" => { "id" => run, "head_branch" => branch, "repository_id" => 1, "head_repository_id" => head } }
  end

  def test_a_marker_names_the_check_and_its_digest
    assert_equal "passed-tests-x86_64-linux-abc", PassedSteps.marker("tests-x86_64-linux", "abc")
  end

  def test_only_another_run_for_trunk_of_this_repository_counts
    found = [artifact(5), artifact(6, branch: "bisect/x"), artifact(7, head: 2), artifact(8, expired: true), artifact(9)]
    github = GitHub.new("actions/artifacts" => [{ "artifacts" => found }])

    assert_equal "9", PassedSteps.new(github:, run: 5).run_for("passed-x")
    assert_equal ["actions/artifacts", { name: "passed-x", per_page: 30 }], github.asked.first
  end

  def test_no_run_when_none_counts
    github = GitHub.new("actions/artifacts" => [{ "artifacts" => [artifact(6, branch: "pr")] }])

    assert_nil PassedSteps.new(github:, run: 5).run_for("passed-x")
  end

  # Several legs' plans share a check, and ask GitHub for it once.
  def test_asks_github_once_for_each_name
    github = GitHub.new("actions/artifacts" => [{ "artifacts" => [] }])
    passed = PassedSteps.new(github:, run: 5)

    2.times { assert_nil passed.run_for("passed-x") }
    assert_equal 1, github.asked.size
  end

  def test_waits_until_this_run_lists_the_artifact
    github = GitHub.new("actions/runs/5/artifacts" => [{ "artifacts" => [] }, { "artifacts" => [{ "expired" => false }] }])
    naps = []
    PassedSteps.new(github:, run: 5, clock: -> { 0 }, nap: -> (seconds) { naps << seconds }).wait("runtime-ios", limit: 60)

    assert_equal [10], naps
    assert_equal ["actions/runs/5/artifacts", { name: "runtime-ios" }], github.asked.last
  end

  def test_gives_up_after_its_limit_naming_the_artifact
    github = GitHub.new("actions/runs/5/artifacts" => [{ "artifacts" => [] }])
    time = 0
    passed = PassedSteps.new(github:, run: 5, clock: -> { time }, nap: -> (seconds) { time += seconds })
    error = assert_raises(RuntimeError) { passed.wait("runtime-ios", limit: 30) }

    assert_includes error.message, "no artifact runtime-ios in run 5 after 30 seconds"
  end
end
