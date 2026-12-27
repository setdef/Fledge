# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/ci_runs"
require_relative "../lib/fledge/version"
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
  # job starts, and Cutter would hold the release for it. A job that needs
  # the release starts after it.
  def test_the_release_job_needs_every_other_job
    later = jobs.select { |_, job| Array(job["needs"]).include?("release") }.keys

    assert_equal ["docs", "homebrew", "rubygems", "scoop", "winget"], later.sort
    assert_equal (jobs.keys - ["release", *later]).sort, Array(jobs.fetch("release").fetch("needs")).sort
  end

  # A job after the release is skipped in a run that released nothing.
  # Unless tasks/ci_runs.rb knows that, such a run proves no version commit
  # after it, and that commit's run does every check again.
  def test_tasks_ci_runs_knows_every_job_after_the_release
    after = ["release"]
    after |= jobs.select { |_, job| Array(job["needs"]).intersect?(after) }.keys while jobs.any? { |id, job| !after.include?(id) && Array(job["needs"]).intersect?(after) }
    names = (after - ["release"]).map { |id| jobs.fetch(id).fetch("name", id) }

    assert_equal (CIRuns::PUBLISHING + CIRuns::UNCOUNTED).sort, names.sort
  end

  # Cutter releases nothing when the two pin different commits of it.
  def test_the_version_and_release_jobs_pin_one_commit_of_cutter
    pins = %w[version release].map { |name| CUTTER.match(jobs.fetch(name).fetch("uses")) }

    assert_equal %w[version release], pins.map { |pin| pin && pin[:workflow] }
    assert_equal 1, pins.map { |pin| pin[:commit] }.uniq.size
  end

  # Fledge has no older version to fix before 1.0.0. Without the setting,
  # Cutter would cut a release branch for the minor version before the
  # newest, for each security fix, and release patches from it.
  def test_below_1_0_0_cutter_carries_no_security_fix_to_a_release_branch
    carried = YAML.safe_load_file(File.join(ROOT, ".config/cutter.yml")).dig("backports", "security")

    assert_equal [], carried if Gem::Version.new(Fledge::VERSION) < Gem::Version.new("1.0.0")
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
    assert_equal (producers.keys + ["plan"]).sort, Array(files.fetch("needs")).sort
  end
end
