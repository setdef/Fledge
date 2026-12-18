# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/ci_plan"
require "open3"
require "yaml"

# The jobs that ci.yml's legs wait for are named in the steps that wait,
# and a job renamed in the matrix would be waited for no longer. The wait
# fails at once for a job the run lacks (PassedSteps#wait), but only in a
# run, so this holds each name to the matrix.
class WorkflowWaitsTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  CI = YAML.load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true)
  CHECK = CI.fetch("jobs").fetch("check")
  LEGS = CHECK.dig("strategy", "matrix", "include")
  FROM_LEG = YAML.load_file(File.join(ROOT, ".github/actions/from-leg/action.yml"))

  # The leg whose job uploads each runtime: the macOS leg builds iOS's,
  # the aarch64 Linux leg ARM64 musl Linux's, and a leg its own
  # platform's.
  UPLOADERS = { "ios" => "arm64-darwin", "aarch64-linux-musl" => "aarch64-linux" }.freeze

  def test_the_audit_waits_for_the_job_of_each_runtime_it_audits_that_another_leg_builds
    step = CHECK.fetch("steps").find { |each| each["name"].to_s.start_with?("Wait for the other legs' runtimes") }
    asks = CIPlan::AUDITED.fetch("audit-linux-x64").flat_map { |platform| waits(step.fetch("run"), platform) }

    expected = %w[x64-mingw-ucrt aarch64-mingw-ucrt arm64-darwin ios aarch64-linux aarch64-linux-musl].map do |platform|
      ["runtime-#{platform}", leg_job(UPLOADERS.fetch(platform, platform))]
    end
    assert_equal expected, asks
  end

  def test_the_android_runtime_is_taken_from_the_job_of_the_leg_that_builds_it
    step = CHECK.fetch("steps").find { |each| each["uses"] == "./.github/actions/from-leg" }

    assert_equal "runtime-android", step.dig("with", "name")
    assert_equal "Check (#{LEGS.find { |leg| leg['leg'] == 'linux-x64' }.fetch('name')})", step.dig("with", "job")
    assert_equal CHECK.fetch("name"), "Check (${{ matrix.name }})"
  end

  # A download that follows a wait reads the listing the wait read. Without
  # a token the action asks another service, keyed by the job's runtime
  # token, which may not find what a run's earlier attempt uploaded; with
  # one it reads the run's listing of artifacts, and takes the newest
  # artifact of a name (read at actions/download-artifact v8.0.2's source).
  def test_a_download_that_follows_a_wait_reads_the_listing_of_this_run
    downloads = [CHECK.fetch("steps"), FROM_LEG.dig("runs", "steps")].flat_map { |steps| downloads_after_a_wait(steps) }

    assert_equal 2, downloads.size
    downloads.each do |download|
      assert_equal "${{ github.token }}", download.dig("with", "github-token"), "#{download.inspect} lacks the run's token"
      assert_equal "${{ github.run_id }}", download.dig("with", "run-id"), "#{download.inspect} lacks the current run's id"
    end
  end

  # The token needs actions: read for the run's listing and for the
  # download (GitHub's REST documentation for List workflow run artifacts
  # and Download an artifact), which the check job takes from the
  # workflow's permissions.
  def test_the_job_that_waits_may_read_actions
    granted = CHECK["permissions"] || CI.fetch("permissions")

    assert_includes %w[read write], granted.fetch("actions")
  end

  # The download steps that come right after a step that waits.
  private def downloads_after_a_wait(steps)
    steps.each_cons(2).filter_map do |wait, download|
      download if wait["run"].to_s.include?("tasks/ci_plan.rb wait") && download["uses"].to_s.start_with?("actions/download-artifact@")
    end
  end

  # What the step's script, as YAML parsed it, asks of ci_plan.rb for
  # +platform+ alone: its arguments, or nothing when it asks for none.
  private def waits(script, platform)
    out, status = Open3.capture2({ "AUDITS" => platform }, "bash", "-c", "ruby() { printf '%s\\n' \"$*\"; }\n#{script}")
    assert_predicate status, :success?
    out.lines(chomp: true).map do |line|
      _, _, artifact, _, job = line.split(" ", 5)
      [artifact, job]
    end
  end

  private def leg_job(platform)
    "Check (#{LEGS.find { |leg| leg['platform'] == platform }.fetch('name')})"
  end
end
