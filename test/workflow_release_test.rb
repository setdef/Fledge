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
  # job starts, and Cutter would hold the release for it.
  def test_the_release_job_needs_every_other_job
    assert_equal (jobs.keys - ["release"]).sort, Array(jobs.fetch("release").fetch("needs")).sort
  end

  # installed.yml checks the newest release once a day, on its own
  # schedule, not after each release.
  def test_installed_yml_checks_the_newest_release_daily
    installed = YAML.load_file(File.join(ROOT, ".github/workflows/installed.yml"))

    refute jobs.key?("installed")
    assert_equal [{ "cron" => "37 22 * * *" }], installed.fetch(true).fetch("schedule")
    assert_includes installed.dig("jobs", "tag", "steps", 0, "run"), "gh release view"
  end

  # Cutter releases nothing when the two pin different commits of it.
  def test_the_version_and_release_jobs_pin_one_commit_of_cutter
    pins = %w[version release].map { |name| CUTTER.match(jobs.fetch(name).fetch("uses")) }

    assert_equal %w[version release], pins.map { |pin| pin && pin[:workflow] }
    assert_equal 1, pins.map { |pin| pin[:commit] }.uniq.size
  end

  def test_the_release_publishes_the_artifact_the_release_files_job_uploads_once_its_producers_end
    files = jobs.fetch("release-files")
    upload = files.fetch("steps").find { |step| step["uses"].to_s.start_with?("actions/upload-artifact@") && step.dig("with", "path") == "${{ runner.temp }}/release" }
    producers = jobs.select do |_, job|
      Array(job["steps"]).any? do |step|
        step["uses"] == "./.github/actions/runtime" ||
          (step["uses"].to_s.start_with?("actions/upload-artifact@") && step.dig("with", "name").to_s.match?(/\A(runtime|example)-/))
      end
    end

    assert_equal upload.dig("with", "name"), jobs.fetch("release").dig("with", "artifact")
    assert_equal producers.keys.sort, Array(files.fetch("needs")).sort
  end

  # The commit's own copy of the page may lag behind its runtimes, so the
  # release publishes the page written from the runtimes it publishes.
  def test_the_release_publishes_the_licensing_page_written_from_its_runtimes
    steps = jobs.fetch("release-files").fetch("steps")
    write = steps.index { |step| step["run"] == 'ruby tasks/licensing_page.rb "$RUNNER_TEMP/runtimes"' }
    download = steps.index { |step| step["uses"].to_s.start_with?("actions/download-artifact@") && step.dig("with", "path") == "${{ runner.temp }}/runtimes" }
    gather = steps.index { |step| step["run"].to_s.include?("tasks/release_files.rb") }

    refute_nil write
    assert_operator download, :<, write
    assert_operator write, :<, gather
    assert_includes steps.fetch(gather).fetch("run"), '"$RUNNER_TEMP/runtimes" "$RUNNER_TEMP/fledge-$version.gem" docs/reference/licensing.md "$RUNNER_TEMP/release"'
  end

  # GitHub refuses the run's token a tag at a commit whose workflow files
  # differ from trunk's tip, as a commit's do whenever a workflow file
  # changed while its run's hours went by, and Cutter then releases
  # nothing. The release job gives it the GitHub App that cut.yml mints
  # tokens from: its ID in the repository variable cut.yml reads, and its
  # key kept in the environment release, as cut.yml keeps it.
  def test_the_release_job_gives_cutter_the_app_cut_yml_uses
    release = jobs.fetch("release")
    minted = %w[cut.yml].map do |name|
      YAML.load_file(File.join(ROOT, ".github/workflows/#{name}"), aliases: true).fetch("jobs").values.filter_map { |job| job["steps"]&.find { |step| step["uses"].to_s.start_with?("actions/create-github-app-token@") } }.first.fetch("with")
    end

    assert_equal "${{ vars.RELEASE_APP_ID }}", release.dig("with", "app-id")
    assert_equal ["${{ vars.RELEASE_APP_ID }}"], minted.map { |with| with.fetch("app-id") }.uniq
    assert_equal({ "app-private-key" => "${{ secrets.RELEASE_APP_PRIVATE_KEY }}" }, release.fetch("secrets"))
    assert_equal ["${{ secrets.RELEASE_APP_PRIVATE_KEY }}"], minted.map { |with| with.fetch("private-key") }.uniq
    assert_equal({ "contents" => "write", "actions" => "write", "issues" => "write" }, release.fetch("permissions"))
  end

  # The environment release lets only runs for trunk, a release/ branch, and
  # a version tag use it, and Cutter's release job names the environment in
  # every run it gets, so a run for another ref (the build cop's bisect
  # branches) would fail at the environment. Cutter previews nothing there.
  def test_the_release_job_names_the_environment_only_in_a_run_for_a_ref_it_allows
    release = jobs.fetch("release")

    assert_equal "${{ (github.ref == 'refs/heads/trunk' || startsWith(github.ref, 'refs/heads/release/') || startsWith(github.ref, 'refs/tags/v')) && 'release' || '' }}", release.dig("with", "app-environment")
    assert_equal "release", YAML.load_file(File.join(ROOT, ".github/workflows/cut.yml"), aliases: true).dig("jobs", "cut", "environment")
  end

  # A pull request's run would refuse Cutter's jobs for its event.
  def test_cutter_runs_for_no_pull_request
    %w[version release-files].each { |name| assert_equal "github.event_name != 'pull_request'", jobs.fetch(name)["if"], name }
    assert_equal "${{ !cancelled() && github.event_name != 'pull_request' }}", jobs.fetch("release")["if"]
  end
end
