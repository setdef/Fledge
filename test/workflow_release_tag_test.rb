# frozen_string_literal: true

require_relative "test_helper"
require "fileutils"
require "open3"
require "tmpdir"
require "yaml"

# What release.yml does with a tag Cutter's release job made. Cutter tags
# a commit in its run of ci.yml with the token of a GitHub App, a push that
# starts release.yml while that run is still going, and the run's own
# release job publishes the release (Cutter's docs/reference/release.md,
# "A GitHub App"). release.yml leaves such a tag to Cutter. A tag that
# cut.yml pushes after the commit's run passed has no run going, so
# release.yml releases it.
class WorkflowReleaseTagTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  COMMIT = "c" * 40

  def jobs
    @jobs ||= YAML.safe_load_file(File.join(ROOT, ".github/workflows/release.yml"), aliases: true).fetch("jobs")
  end

  def test_the_check_runs_unless_a_run_of_the_commit_has_not_finished
    check = jobs.fetch("check")

    assert_equal "cutter", check.fetch("needs")
    assert_equal "${{ !cancelled() && needs.cutter.result != 'failure' && needs.cutter.outputs.run == '' }}", check.fetch("if")
  end

  # What needs the check is skipped with it.
  def test_what_needs_the_check_is_skipped_with_it
    assert_equal "check", jobs.fetch("release").fetch("needs")
    assert_includes jobs.fetch("rubygems").fetch("needs"), "check"
    assert_equal "release", jobs.fetch("installed").fetch("needs")
  end

  def test_only_a_push_asks_which_run_of_the_commit_has_not_finished
    job = jobs.fetch("cutter")

    assert_equal "github.event_name == 'push'", job.fetch("if")
    assert_equal({ "contents" => "read", "actions" => "read" }, job.fetch("permissions"))
    assert_equal "${{ steps.pending.outputs.run }}", job.dig("outputs", "run")
    assert_equal "refs/tags/${{ env.TAG }}", job.fetch("steps").first.dig("with", "ref")
  end

  def test_it_says_which_run_releases_the_tag
    output, status, outputs = run_step(pending: "4242")

    assert_predicate status, :success?, output
    assert_equal "run=4242\n", outputs
    assert_includes output, "::notice::Run 4242 of ci.yml on #{COMMIT} has not finished, so its release job releases the tag, and this run has nothing to do"
  end

  def test_it_says_nothing_when_no_run_of_the_commit_is_going
    output, status, outputs = run_step(pending: "")

    assert_predicate status, :success?, output
    assert_equal "run=\n", outputs
    refute_includes output, "::notice"
  end

  # A step that ignored a failed ci_runs.rb would let release.yml publish
  # while Cutter's run was still going.
  def test_it_fails_when_the_runs_cannot_be_read
    output, status, outputs = run_step(pending: "", fail: true)

    refute_predicate status, :success?, output
    assert_equal "", outputs
  end

  # Runs the pending step in a new folder where ruby answers as
  # tasks/ci_runs.rb does, and git answers the commit. Answers the output,
  # the status, and what the step wrote to GITHUB_OUTPUT.
  private def run_step(pending:, fail: false)
    step = jobs.fetch("cutter").fetch("steps").find { |each| each["id"] == "pending" }
    Dir.mktmpdir do |dir|
      bin = File.join(dir, "bin")
      FileUtils.mkdir_p(bin)
      stand_in(bin, "git", "echo #{COMMIT}")
      stand_in(bin, "ruby", fail ? "echo 'ci_runs.rb: GitHub answered 502' >&2; exit 1" : "[ \"$1 $2 $3\" = \"tasks/ci_runs.rb pending #{COMMIT}\" ] && echo #{pending}")
      outputs = File.join(dir, "outputs")
      env = { "PATH" => [bin, ENV.fetch("PATH")].join(File::PATH_SEPARATOR), "GITHUB_OUTPUT" => outputs, "GH_TOKEN" => "token" }
      output, status = Open3.capture2e(env, "bash", "--noprofile", "--norc", "-eo", "pipefail", "-c", step.fetch("run"), chdir: dir)
      [output, status, File.exist?(outputs) ? File.read(outputs) : ""]
    end
  end

  private def stand_in(bin, name, answer)
    path = File.join(bin, name)
    File.write(path, "#!/usr/bin/env bash\n#{answer}\n")
    File.chmod(0o755, path)
  end
end
