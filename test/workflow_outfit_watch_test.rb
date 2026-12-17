# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# outfit-watch.yml, which starts the pin watch when Outfit has published
# a release newer than the outfit pin (issue 297). GitHub starts a
# scheduled run hours late or not at all, so it also runs each time a run
# of CI on trunk ends, and starts the pin watch with workflow_dispatch,
# which a run's own token may do.
class WorkflowOutfitWatchTest < Minitest::Test
  WORKFLOW = File.expand_path("../.github/workflows/outfit-watch.yml", __dir__)

  def test_it_runs_when_a_run_of_ci_on_trunk_ends_on_a_schedule_and_by_hand
    on = workflow.fetch(true)

    assert_equal({ "workflows" => ["CI"], "types" => ["completed"], "branches" => ["trunk"] }, on.fetch("workflow_run"))
    assert on.key?("schedule")
    assert on.key?("workflow_dispatch")
  end

  # Reading the pin watch's runs and starting one, and nothing else: no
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

  def test_it_reads_trunks_pin_and_runs_the_script
    steps = workflow.dig("jobs", "watch", "steps")
    checkout = steps.find { |step| step["uses"].to_s.start_with?("actions/checkout@") }

    assert_equal "trunk", checkout.dig("with", "ref")
    assert_equal false, checkout.dig("with", "persist-credentials")
    assert_equal ".github/scripts/outfit-watch.sh", steps.last.fetch("run")
    assert_equal "${{ github.token }}", steps.last.dig("env", "GH_TOKEN")
  end

  # Psych reads the key on as true.
  private def workflow = YAML.safe_load_file(WORKFLOW, aliases: true)
end
