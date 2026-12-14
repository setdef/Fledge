# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# How trunk's licensing record keeps up with the runtimes: each run of
# ci.yml writes it from the runtimes it built or took, and fails only when
# a runtime breaks Outfit's licensing rulings or the page can't be written, never
# because trunk's copy is behind; once a run on trunk passed,
# licensing-record.yml pushes what that run wrote.
class WorkflowLicensingRecordTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  ARTIFACT = "licensing-record"

  def ci = workflow("ci.yml")
  def record = workflow("licensing-record.yml")
  def job = record.dig("jobs", "record")

  def test_no_step_of_ci_compares_trunks_record_with_the_runtimes
    runs = ci.fetch("jobs").values.flat_map { |each| each.fetch("steps", []) }.filter_map { |step| step["run"] }

    refute(runs.any? { |run| run.include?("licensing_page.rb --check") })
    refute ci.fetch("jobs").key?("licensing-page")
  end

  # The release-files job writes the record and the page from the
  # runtimes the release publishes, and keeps the record for this
  # workflow.
  def test_the_release_files_job_keeps_the_record_it_wrote_from_the_runtimes
    steps = ci.dig("jobs", "release-files", "steps")
    write = steps.index { |step| step["run"] == 'ruby tasks/licensing_page.rb "$RUNNER_TEMP/runtimes"' }
    upload = steps.index { |step| step["uses"].to_s.start_with?("actions/upload-artifact@") && step.dig("with", "name") == ARTIFACT }

    refute_nil upload
    assert_operator write, :<, upload
    assert_equal "runtime/audited.yml", steps.fetch(upload).dig("with", "path")
  end

  def test_it_follows_every_run_of_ci_on_trunk
    trigger = record.fetch(true).fetch("workflow_run")

    assert_equal [ci.fetch("name")], trigger.fetch("workflows")
    assert_equal ["completed"], trigger.fetch("types")
    assert_equal ["trunk"], trigger.fetch("branches")
    assert_equal ["workflow_run"], record.fetch(true).keys
  end

  # Only a run that passed every job, of a push or a dispatch on this
  # repository's trunk: a pull request's run takes its workflow from the
  # pull request, and a fork's can name its branch trunk.
  def test_it_takes_the_record_only_from_a_passing_run_of_trunk_itself
    condition = job.fetch("if")

    assert_includes condition, "github.event.workflow_run.conclusion == 'success'"
    assert_includes condition, %(contains(fromJSON('["push", "workflow_dispatch"]'), github.event.workflow_run.event))
    assert_includes condition, "github.event.workflow_run.head_repository.full_name == github.repository"
  end

  # The run's own token, whose push starts no workflow, so the record's
  # commit starts no chain of runs; no App, no environment, no secret.
  def test_it_pushes_with_the_runs_token_alone
    assert_equal({}, record.fetch("permissions"))
    assert_equal({ "contents" => "write", "actions" => "read" }, job.fetch("permissions"))
    refute job.key?("environment")
    refute_includes YAML.dump(job), "secrets."
    refute_includes YAML.dump(job), "create-github-app-token"
  end

  def test_it_pushes_the_record_of_the_run_that_passed
    steps = job.fetch("steps")
    checkout = steps.first
    download = steps.find { |step| step["uses"].to_s.start_with?("actions/download-artifact@") }
    push = steps.last

    assert_equal({ "ref" => "trunk", "fetch-depth" => 0 }, checkout.fetch("with"))
    assert_equal ARTIFACT, download.dig("with", "name")
    assert_equal "${{ github.event.workflow_run.id }}", download.dig("with", "run-id")
    assert_equal '.github/scripts/licensing-record.sh "$RUN" "$COMMIT" "$RUNNER_TEMP/licensing-record"', push.fetch("run")
    assert_equal "${{ runner.temp }}/licensing-record", download.dig("with", "path")
    assert_equal({ "RUN" => "${{ github.event.workflow_run.id }}", "COMMIT" => "${{ github.event.workflow_run.head_sha }}" }, push.fetch("env"))
    assert_includes File.read(File.join(ROOT, ".github/scripts/licensing-record.sh")), '"$dir/audited.yml"'
  end

  # Two at once would both push the same files.
  def test_one_push_at_a_time
    assert_equal({ "group" => "licensing-record", "cancel-in-progress" => false }, job.fetch("concurrency"))
  end

  private def workflow(name)
    YAML.load_file(File.join(ROOT, ".github", "workflows", name), aliases: true)
  end
end
