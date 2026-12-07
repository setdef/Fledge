# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# How ci.yml calls Cutter's release workflow, which releases a run's
# commit only once every other job of the run passed, from the one
# artifact named in its input (Cutter's docs/reference/release.md).
class WorkflowReleaseTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  CUTTER = %r{\Asetdef/Cutter/\.github/workflows/(?<workflow>version|release)\.yml@(?<commit>\h{40})\z}

  def jobs
    @jobs ||= YAML.load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true).fetch("jobs")
  end

  # A job left out of its needs could still be running when the release
  # job starts, and Cutter would hold the release for it. A job that
  # needs the release job comes after it, and Cutter doesn't wait for it.
  def test_the_release_job_needs_every_other_job
    after = jobs.select { |_, job| Array(job["needs"]).include?("release") }.keys

    assert_equal ["installed"], after
    assert_equal (jobs.keys - ["release", *after]).sort, Array(jobs.fetch("release").fetch("needs")).sort
  end

  # installed.yml checks a release once it is published, as a workflow of
  # its own, from a job that skips no run: a skipped job keeps a run from
  # counting as passed on every job.
  def test_installed_yml_is_started_for_a_release_cutter_published
    job = jobs.fetch("installed")
    step = job.fetch("steps").first

    assert_nil job["if"]
    assert_equal "needs.release.outputs.published == 'true'", step["if"]
    assert_includes step["run"], "gh workflow run installed.yml"
    assert_equal({ "actions" => "write" }, job["permissions"])
  end

  # Cutter releases nothing when the two pin different commits of it.
  def test_the_version_and_release_jobs_pin_one_commit_of_cutter
    pins = %w[version release].map { |name| CUTTER.match(jobs.fetch(name).fetch("uses")) }

    assert_equal %w[version release], pins.map { |pin| pin && pin[:workflow] }
    assert_equal 1, pins.map { |pin| pin[:commit] }.uniq.size
  end

  def test_the_release_publishes_the_artifact_the_release_files_job_uploads_once_its_producers_end
    files = jobs.fetch("release-files")
    upload = files.fetch("steps").find { |step| step["uses"].to_s.start_with?("actions/upload-artifact@") }
    producers = jobs.select do |_, job|
      Array(job["steps"]).any? { |step| step["uses"].to_s.start_with?("actions/upload-artifact@") && step.dig("with", "name").to_s.match?(/\A(runtime|example)-/) }
    end

    assert_equal upload.dig("with", "name"), jobs.fetch("release").dig("with", "artifact")
    assert_equal producers.keys.sort, Array(files.fetch("needs")).sort
  end

  # A pull request's run would refuse Cutter's jobs for its event.
  def test_cutter_runs_for_no_pull_request
    %w[version release-files].each { |name| assert_equal "github.event_name != 'pull_request'", jobs.fetch(name)["if"], name }
    assert_equal "${{ !cancelled() && github.event_name != 'pull_request' }}", jobs.fetch("release")["if"]
  end
end
