# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/ci_plan"
require_relative "../tasks/ci_runs"
require "yaml"

# The documentation site is published after each release, by a workflow of
# its own that ci.yml's last job starts, so that a site that can't be built
# or published never turns trunk's run red, holds a release, or has a commit
# reverted.
class WorkflowDocsSiteTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def workflow(name) = YAML.load_file(File.join(ROOT, ".github/workflows", name), aliases: true)

  def job = workflow("ci.yml").fetch("jobs").fetch("docs")

  # A commit that would stop the site's build turns trunk red, on a leg the
  # run has anyway, and only when what the site is built from has changed.
  def test_the_x86_64_linux_leg_builds_the_site_when_the_plan_calls_for_it
    step = workflow("ci.yml").dig("jobs", "check", "steps").find { |each| each["run"].to_s.include?("bin/build-site") }

    assert_includes CIPlan::LEGS.fetch("linux-x64"), "site"
    assert_equal "matrix.leg == 'linux-x64' && steps.plan.outputs.site == 'true'", step.fetch("if")
    assert_includes step.fetch("run"), "git fetch --no-tags --depth 1 origin 'refs/tags/v*:refs/tags/v*'"
  end

  def test_the_job_starts_after_a_release_and_in_no_other_run
    assert_includes job.fetch("needs"), "release"
    assert_equal "${{ !cancelled() && needs.release.outputs.published == 'true' }}", job.fetch("if")
  end

  def test_its_failure_leaves_the_run_green
    assert_equal true, job.fetch("continue-on-error")
    assert_equal({ "actions" => "write" }, job.fetch("permissions"))
  end

  def test_it_starts_the_workflow_of_the_site_on_trunk
    assert_includes job.fetch("steps").map { |step| step["run"] }.join, "gh workflow run docs.yml --ref trunk"
  end

  # A push starts nothing: the site is published after a release, and when a
  # person asks for it.
  def test_the_workflow_of_the_site_runs_only_when_it_is_started
    # YAML 1.1 reads the key "on" as true.
    assert_equal ["workflow_dispatch"], workflow("docs.yml").fetch(true).keys
  end

  # A version commit's run skips its checks only when each job of its
  # parent's run passed (tasks/version_commit.rb), and this job is skipped in
  # a run that released nothing.
  def test_the_job_is_one_that_a_green_run_does_not_count
    assert_includes CIRuns::UNCOUNTED, job.fetch("name")
  end
end
