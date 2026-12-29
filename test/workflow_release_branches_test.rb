# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# From 1.0.0 on, Cutter takes fixes to a release/ branch of each older
# version that still gets them, and releases them from a run of ci.yml
# there. A step that serves trunk's runs alone would hold back a fix, or
# have the build cop revert it.
class WorkflowReleaseBranchesTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  BRANCHES = ["trunk", "release/**"].freeze
  ON_A_RELEASE_BRANCH = "startsWith(github.ref, 'refs/heads/release/')"

  # YAML 1.1 reads the key "on" as true.
  def test_ci_and_the_build_cop_run_for_release_branches
    assert_equal BRANCHES, ci.dig(true, "push", "branches")
    assert_equal BRANCHES, workflow("build-cop.yml").dig(true, "workflow_run", "branches")
  end

  # They write to trunk, or run again a workflow that has no part in a
  # release.
  def test_the_workflows_that_keep_trunk_follow_trunk_alone
    %w[licensing-record.yml outfit-watch.yml runnerless.yml].each do |name|
      assert_equal %w[trunk], workflow(name).dig(true, "workflow_run", "branches"), name
    end
  end

  # The cop waits for the runs it started, and Cutter for the one that
  # releases.
  def test_no_newer_run_cancels_a_release_branchs_or_replaces_one_that_cutter_started
    assert_includes ci.dig("concurrency", "cancel-in-progress"), "&& !#{ON_A_RELEASE_BRANCH}"
    assert_includes ci.dig("concurrency", "group"), "((github.ref == 'refs/heads/trunk' || #{ON_A_RELEASE_BRANCH}) && (github.event_name == 'workflow_dispatch' || github.run_attempt != '1'))"
  end

  # The next fix for the same version goes by them.
  def test_a_release_branchs_run_records_what_passed
    steps = YAML.load_file(File.join(ROOT, ".github/actions/passed/action.yml")).dig("runs", "steps")

    assert_equal ["github.ref == 'refs/heads/trunk' || #{ON_A_RELEASE_BRANCH}"], steps.map { |step| step.fetch("if") }.uniq
  end

  # stale_caches.rb deletes the set that an older version's runs saved.
  def test_a_release_branchs_run_fetches_the_gradle_dependencies_it_lacks
    assert_includes leg_step("tasks/gradle_dependencies.rb seed").fetch("if"), "|| #{ON_A_RELEASE_BRANCH} ||"
  end

  # An older version's settings of the site don't fit the releases since.
  def test_a_release_branchs_run_builds_the_site_from_its_own_pages
    assert_includes leg_step("bin/build-site").fetch("run"), %(if [[ "$GITHUB_REF" != refs/heads/release/* ]]; then\n  echo "Fetching the release tags)
  end

  private def leg_step(command) = ci.dig("jobs", "check", "steps").find { |step| step["run"].to_s.include?(command) }

  private def ci = workflow("ci.yml")

  private def workflow(name) = YAML.load_file(File.join(ROOT, ".github/workflows", name), aliases: true)
end
