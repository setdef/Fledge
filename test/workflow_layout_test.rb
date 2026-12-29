# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# ci.yml holds at most one job on each kind of runner, so that a run never
# holds more than one of setdef's five macOS runners (ADR 116): the checks
# are one matrix with a leg on each of five kinds, and fail-fast on, so
# that the first failing step fails its leg and the run, and GitHub cancels
# the other legs; before them, on Linux, Cutter's prepare job and then the
# plan; after them, on Linux, the release's files, and the release, and
# then the jobs that publish the release, WinGet's on Windows.
class WorkflowLayoutTest < Minitest::Test
  CI = YAML.load_file(File.expand_path("../.github/workflows/ci.yml", __dir__), aliases: true)
  KINDS = { "ubuntu-24.04" => "Linux", "ubuntu-24.04-arm" => "Linux", "macos-26" => "macOS", "windows-latest" => "Windows", "windows-11-arm" => "Windows" }.freeze

  def jobs = CI.fetch("jobs")
  def legs = jobs.dig("check", "strategy", "matrix", "include")

  # Every leg takes the Ruby mise.toml pins from mise, as every other tool:
  # Outfit's prebuilt ruby on every system, whose pin the pin watch moves.
  # No action that lists the Rubies it knows installs one, so no new
  # release of Ruby waits for a person to move such an action's pin. A
  # Windows leg also names the MSYS2 that compiles its gems' C, which
  # Outfit's ruby doesn't bring.
  def test_each_leg_takes_its_ruby_from_mise
    check = jobs.fetch("check")

    refute(check.fetch("steps").any? { |step| step["uses"].to_s.start_with?("ruby/setup-ruby@") })
    assert_nil check.dig("env", "MISE_DISABLE_TOOLS")
    legs.each do |leg|
      tools = leg.fetch("mise").split

      assert tools.empty? || tools.include?("ruby"), "#{leg.fetch('leg')} installs every tool, or names ruby"
      assert_includes tools, "http:msys2", leg.fetch("leg") if leg.fetch("system") == "Windows"
    end
  end

  # A leg checks its own kind of system wherever it runs: a step's
  # condition reads matrix.system, never the machine's runner.os, which
  # is Linux for an idle leg.
  def test_each_leg_names_its_system_and_every_step_reads_it_not_the_machines
    legs.each { |leg| assert_equal KINDS.fetch(leg.fetch("os")), leg.fetch("system"), leg.fetch("leg") }
    jobs.dig("check", "steps").each do |step|
      refute_includes step["if"].to_s, "runner.os", step["name"]
    end
  end

  def test_every_other_job_comes_before_the_legs_or_after_them_on_linux
    assert_equal "prepare", jobs.dig("plan", "needs")
    assert_equal %w[prepare plan], jobs.dig("check", "needs")
    (jobs.keys - %w[prepare plan check]).each do |name|
      job = jobs.fetch(name)

      assert_includes Array(job["needs"]), "check", name
      assert_includes [nil, "ubuntu-24.04"], job["runs-on"], name
    end
  end

  # fail-fast cancels the other legs, and marks the failed one failed,
  # where a step that canceled the run marked every job canceled (#316).
  def test_no_step_cancels_the_run
    steps = jobs.values.flat_map { |job| job.fetch("steps", []) }

    assert(steps.none? { |step| step.dig("with", "script").to_s.include?("cancelWorkflowRun") })
  end

  def test_each_leg_has_a_name_and_a_time_limit_of_its_own
    assert_equal legs.size, legs.map { |leg| leg.fetch("leg") }.uniq.size
    legs.each { |leg| assert_operator leg.fetch("minutes"), :<, 360, leg.fetch("leg") }
    assert_equal "${{ matrix.minutes }}", jobs.dig("check", "timeout-minutes")
  end

  # The platforms a step's name may give, literally or as the leg's.
  PLATFORMS = /\$\{\{ matrix\.(?:platform|musl) \}\}|\$\{\{ steps\.plan\.outputs\.audits \}\}|\b(x86_64-linux|aarch64-linux|arm64-darwin|x64-mingw-ucrt|aarch64-mingw-ucrt|ios|android)\b/

  # A failed step's name is what a run's page and the build cop show, so
  # it says what the step checks and on which platform, not the action it
  # uses.
  def test_every_step_of_a_leg_has_a_name_that_gives_its_platform
    jobs.dig("check", "steps").each_with_index do |step, index|
      name = step["name"]

      refute_nil name, "step #{index} of the legs (#{step['uses']}) has no name"
      assert_match PLATFORMS, name, "step #{index} of the legs gives no platform"
    end
  end

  # tasks/ci_plan.rb plans for each leg by its name.
  def test_the_plan_knows_every_leg
    require_relative "../tasks/ci_plan"

    assert_equal CIPlan::LEGS.keys.sort, legs.map { |leg| leg.fetch("leg") }.sort
  end
end
