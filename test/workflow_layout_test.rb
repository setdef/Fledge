# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# ci.yml holds at most one job on each kind of runner, so that a run never
# holds more than one of setdef's five macOS runners (issue 307): the
# checks are one matrix with a leg on each of five kinds, and fail-fast
# on, so that the first failing step fails its leg and the run, and GitHub
# cancels the other legs; after them, on Linux, the licensing page's
# check, Cutter's version workflow, the release's files, and the release.
class WorkflowLayoutTest < Minitest::Test
  CI = YAML.load_file(File.expand_path("../.github/workflows/ci.yml", __dir__), aliases: true)
  KINDS = %w[ubuntu-24.04 ubuntu-24.04-arm macos-26 windows-latest windows-11-arm].freeze

  def jobs = CI.fetch("jobs")
  def legs = jobs.dig("check", "strategy", "matrix", "include")

  def test_the_checks_are_one_matrix_with_a_leg_on_each_kind_of_runner_and_fail_fast_on
    check = jobs.fetch("check")

    assert_equal KINDS.sort, legs.map { |leg| leg.fetch("os") }.sort
    assert_equal "${{ matrix.os }}", check.fetch("runs-on")
    assert check.dig("strategy", "fail-fast")
    assert_nil check["needs"], "a leg waits for no job, and no leg can wait for another"
  end

  def test_every_other_job_comes_after_the_legs_on_linux
    (jobs.keys - ["check"]).each do |name|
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
  PLATFORMS = /\$\{\{ matrix\.platform \}\}|\$\{\{ steps\.plan\.outputs\.audits \}\}|\b(x86_64-linux|aarch64-linux|arm64-darwin|x64-mingw-ucrt|aarch64-mingw-ucrt|ios|android)\b/

  # A failed step's name is what a run's page and the build cop show, so
  # it says what the step checks and on which platform (issue 307,
  # requirement 10), not the action it uses.
  def test_every_step_of_a_leg_has_a_name_that_gives_its_platform
    jobs.dig("check", "steps").each_with_index do |step, index|
      name = step["name"]

      refute_nil name, "step #{index} of the legs (#{step['uses']}) has no name"
      assert_match PLATFORMS, name, "step #{index} of the legs gives no platform"
    end
  end

  # Pairs of steps whose order issue 307's requirement 3 gives, from how
  # often each failed on trunk per minute it took: the first of each pair
  # runs before the second. Each is the start of a step's name.
  ORDER = [
    ["Run the gate", "Build the x64-mingw-ucrt runtime"],
    ["Audit the whole upstream tree of x64-mingw-ucrt", "Build the ${{ matrix.platform }} runtime"],
    ["Give the run the ${{ matrix.platform }} runtime", "Check the license audit, release assets, and SBOM of x64-mingw-ucrt"],
    ["Check the license audit, release assets, and SBOM of x64-mingw-ucrt", "Run the tests"],
    ["Compare stock Ruby and the built app with ruby/spec (${{ matrix.platform }})", "Run the tests"],
    ["Run the tests", "Build the ios runtime"],
    ["Run the iOS integration tests", "Build the apps whose files changed"],
    ["Build the apps whose files changed", "Replace libcrypt in hello"],
    ["Replace libcrypt in hello", "Build the ${{ matrix.platform }}-musl runtime"],
    ["Write test/fixtures/mobile_app's Android project", "Replace GMP in hello"],
    ["Write test/fixtures/mobile_app's Android project", "Build the phone apps whose files changed with fledge ios project"],
    ["Build the phone apps whose files changed with fledge ios project", "Compare stock Ruby and the app in the iOS Simulator"],
    ["Run ruby/spec, the phone apps, and the device's integration tests on the emulator with 16 KB pages", "Compare stock Ruby and the built app with ruby/spec, in Alpine"],
  ].freeze

  def test_each_leg_runs_its_checks_in_the_order_of_their_failures_per_minute
    names = jobs.dig("check", "steps").map { |step| step.fetch("name", "") }
    ORDER.each do |first, second|
      earliest = names.index { |name| name.start_with?(first) }
      latest = names.rindex { |name| name.start_with?(second) }

      refute_nil earliest, first
      refute_nil latest, second
      assert_operator earliest, :<, latest, "#{first} runs after #{second}"
    end
  end

  # ruby/spec fails more often per minute than the tests on macOS and
  # Windows, and less than every other check on Linux.
  def test_ruby_spec_runs_before_the_tests_on_macos_and_windows_and_last_on_linux
    steps = jobs.dig("check", "steps")
    spec = steps.each_index.select { |index| steps[index]["run"].to_s.match?(%r{ruby tasks/ruby_spec\.rb "\$PLATFORM"\z}) && !steps[index]["run"].include?("docker") }
    tests = steps.index { |step| step["name"].to_s.start_with?("Run the tests") }
    emulator = steps.rindex { |step| step["name"].to_s.include?("on the emulator") }

    assert_equal 2, spec.size
    early, late = spec
    assert_includes steps[early]["if"], "runner.os != 'Linux'"
    assert_operator early, :<, tests
    assert_includes steps[late]["if"], "runner.os == 'Linux'"
    assert_operator late, :>, emulator
  end

  # tasks/ci_plan.rb plans for each leg by its name.
  def test_the_plan_knows_every_leg
    require_relative "../tasks/ci_plan"

    assert_equal CIPlan::LEGS.keys.sort, legs.map { |leg| leg.fetch("leg") }.sort
  end
end
