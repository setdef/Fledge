# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# How ci.yml calls Cutter's release workflow, which releases a run's
# commit only once every other job of the run passed, from the one
# artifact named in its input (Cutter's docs/reference/release.md).
class WorkflowReleaseTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  CUTTER = %r{\Asetdef/Cutter/\.github/workflows/(?<workflow>prepare|release)\.yml@(?<commit>\h{40})\z}

  def jobs
    @jobs ||= YAML.load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true).fetch("jobs")
  end

  # A job left out of its needs could still be running when the release
  # job starts, and Cutter would hold the release for it. A job that needs
  # the release starts after it.
  def test_the_release_job_needs_every_other_job
    later = jobs.select { |_, job| Array(job["needs"]).include?("release") }.keys

    assert_equal ["docs", "homebrew", "rubygems", "scoop", "winget"], later.sort
    assert_equal (jobs.keys - ["release", *later]).sort, Array(jobs.fetch("release").fetch("needs")).sort
  end

  # A job that GitHub skipped hasn't passed, so no job that the release
  # waits for is skipped as a whole: a run with nothing for it to do starts
  # it, and it passes. Cutter's release job says itself that it releases
  # nothing from a pull request's run. It alone has a condition, so that it
  # starts after a job failed too.
  def test_no_job_that_a_release_comes_from_is_skipped_as_a_whole
    before = jobs.slice(*Array(jobs.fetch("release").fetch("needs")), "release")

    assert_equal({ "release" => "${{ !cancelled() }}" }, before.filter_map { |name, job| [name, job["if"]] if job.key?("if") }.to_h)
  end

  # Cutter's release job tags the commit that its prepare job made, and goes
  # by the record that the one leaves for the other.
  def test_the_prepare_and_release_jobs_pin_one_commit_of_cutter
    pins = %w[prepare release].map { |name| CUTTER.match(jobs.fetch(name).fetch("uses")) }

    assert_equal %w[prepare release], pins.map { |pin| pin && pin[:workflow] }
    assert_equal 1, pins.map { |pin| pin[:commit] }.uniq.size
  end

  # A checkout with no ref has the files before Cutter's commit, whose
  # version and changelog the release doesn't have, and nothing would fail.
  def test_every_job_before_the_release_checks_out_the_commit_that_prepare_gives
    before = jobs.select { |name, _| Array(jobs.fetch("release").fetch("needs")).include?(name) && name != "prepare" }

    assert_equal %w[check plan release-files], before.keys.sort
    before.each do |name, job|
      checkout = job.fetch("steps").find { |step| step["uses"].to_s.start_with?("actions/checkout@") }

      assert_equal "${{ needs.prepare.outputs.commit }}", checkout.dig("with", "ref"), name
      assert_includes Array(job.fetch("needs")), "prepare", name
    end
  end

  def test_the_release_publishes_the_artifact_the_release_files_job_uploads_once_its_producers_end
    files = jobs.fetch("release-files")
    upload = files.fetch("steps").find { |step| step["uses"].to_s.start_with?("actions/upload-artifact@") && step.dig("with", "path") == "${{ runner.temp }}/release" }
    producers = jobs.select do |_, job|
      Array(job["steps"]).any? do |step|
        step["uses"] == "./.github/actions/runtime" ||
          (step["uses"].to_s.start_with?("actions/upload-artifact@") && step.dig("with", "name").to_s.match?(/\A(runtime|example|fledge-app)-/))
      end
    end

    assert_equal upload.dig("with", "name"), jobs.fetch("release").dig("with", "artifact")
    # The plan, too, which says whether the run gathers the Fledge apps.
    # And prepare, which gives the commit.
    assert_equal (producers.keys + %w[plan prepare]).sort, Array(files.fetch("needs")).sort
  end
end
