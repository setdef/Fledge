# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# ci.yml holds at most one job on each kind of runner, so that a run never
# holds more than one of setdef's five macOS runners (issue 307): the
# checks are one matrix with a leg on each of five kinds, and fail-fast
# on, so that the first failing step fails its leg and the run, and GitHub
# cancels the other legs; after them, on Linux, the licensing page's
# check, Cutter's version workflow, the release's files, and the release.
class WorkflowLayoutTest < Minitest::Test
  CI = YAML.load_file(File.expand_path("../.github/workflows/ci.yml", __dir__), aliases: true)
  KINDS = %w[ubuntu-24.04 ubuntu-24.04-arm macos-26 windows-latest windows-11-arm].freeze

  def jobs = CI.fetch("jobs")
  def legs = jobs.dig("check", "strategy", "matrix", "include")

  def test_the_checks_are_one_matrix_with_a_leg_on_each_kind_of_runner_and_fail_fast_on
    check = jobs.fetch("check")

    assert_equal KINDS.sort, legs.map { |leg| leg.fetch("os") }.sort
    assert_equal "${{ matrix.os }}", check.fetch("runs-on")
    assert check.dig("strategy", "fail-fast")
    assert_nil check["needs"], "a leg waits for no job, and no leg can wait for another"
  end

  def test_every_other_job_comes_after_the_legs_on_linux
    (jobs.keys - ["check"]).each do |name|
      job = jobs.fetch(name)

      assert_includes Array(job["needs"]), "check", name
      assert_includes [nil, "ubuntu-24.04"], job["runs-on"], name
    end
  end

  # fail-fast cancels the other legs, and marks the failed one failed,
  # where a step that canceled the run marked every job canceled (#316).
  def test_no_step_cancels_the_run
    steps = jobs.values.flat_map { |job| job.fetch("steps", []) }

    assert(steps.none? { |step| step.dig("with", "script").to_s.include?("cancelWorkflowRun") })
  end

  def test_each_leg_has_a_name_and_a_time_limit_of_its_own
    assert_equal legs.size, legs.map { |leg| leg.fetch("leg") }.uniq.size
    legs.each { |leg| assert_operator leg.fetch("minutes"), :<, 360, leg.fetch("leg") }
    assert_equal "${{ matrix.minutes }}", jobs.dig("check", "timeout-minutes")
  end

  # tasks/ci_plan.rb plans for each leg by its name.
  def test_the_plan_knows_every_leg
    require_relative "../tasks/ci_plan"

    assert_equal CIPlan::LEGS.keys.sort, legs.map { |leg| leg.fetch("leg") }.sort
  end
end
