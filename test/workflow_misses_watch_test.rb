# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# misses-watch.yml, which starts misses.yml, the daily check of what
# lib/'s tests miss, when GitHub hasn't started it on its schedule
# (issue 500). GitHub starts a scheduled run hours late or not at all, so
# it also runs each time a run of CI on trunk ends, and starts misses.yml
# with workflow_dispatch, which the workflow's token may do.
class WorkflowMissesWatchTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def test_it_runs_when_a_run_of_ci_on_trunk_ends_on_a_schedule_and_by_hand
    on = workflow.fetch(true)

    assert_equal({ "workflows" => ["CI"], "types" => ["completed"], "branches" => ["trunk"] }, on.fetch("workflow_run"))
    assert on.key?("schedule")
    assert on.key?("workflow_dispatch")
  end

  # The script reads the time of day from this schedule, and can't read
  # a list, a range, or a step.
  def test_misses_yml_is_scheduled_at_one_time_of_day
    crons = YAML.safe_load_file(File.join(ROOT, ".github/workflows/misses.yml")).fetch(true).fetch("schedule")

    assert_equal 1, crons.size
    assert_match(/\A\d+ \d+ \* \* \*\z/, crons.first.fetch("cron"))
  end

  # Reading misses.yml's runs and starting one, and nothing else: no
  # environment, no secret, and no push.
  def test_its_job_may_read_the_checkout_and_start_a_workflow_and_nothing_more
    job = workflow.fetch("jobs").fetch("watch")

    assert_equal({ "contents" => "read", "actions" => "write" }, job.fetch("permissions"))
    refute job.key?("environment")
    refute_includes YAML.dump(job), "secrets."
    assert_equal({}, workflow.fetch("permissions"))
  end

  # A pull request's run of CI says nothing about trunk.
  def test_a_pull_requests_run_of_ci_starts_nothing
    assert_includes workflow.dig("jobs", "watch", "if"), "github.event.workflow_run.event != 'pull_request'"
  end

  def test_it_reads_trunks_misses_yml_and_runs_the_script
    steps = workflow.dig("jobs", "watch", "steps")
    checkout = steps.find { |step| step["uses"].to_s.start_with?("actions/checkout@") }

    assert_equal "trunk", checkout.dig("with", "ref")
    assert_equal false, checkout.dig("with", "persist-credentials")
    assert_includes checkout.dig("with", "sparse-checkout"), ".github/workflows/misses.yml"
    assert_equal ".github/scripts/misses-watch.sh", steps.last.fetch("run")
    assert_equal "${{ github.token }}", steps.last.dig("env", "GH_TOKEN")
  end

  # Psych reads the key on as true.
  private def workflow = YAML.safe_load_file(File.join(ROOT, ".github/workflows/misses-watch.yml"), aliases: true)
end
