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

  # The leg whose job uploads each runtime: the macOS leg builds iOS's,
  # and a leg its own platform's.
  UPLOADERS = { "ios" => "arm64-darwin" }.freeze

  def test_the_audit_waits_for_the_job_of_each_runtime_it_audits_that_another_leg_builds
    step = CHECK.fetch("steps").find { |each| each["name"].to_s.start_with?("Wait for the other legs' runtimes") }
    asks = CIPlan::AUDITED.fetch("audit-linux-x64").flat_map { |platform| waits(step.fetch("run"), platform) }

    expected = %w[x64-mingw-ucrt aarch64-mingw-ucrt arm64-darwin ios aarch64-linux].map do |platform|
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
