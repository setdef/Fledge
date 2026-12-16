# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# ci.yml holds at most one job on each kind of runner, so that a run never
# holds more than one of setdef's five macOS runners (issue 307): before
# them, on Linux, the plan; the checks are one matrix with a leg on each
# of five kinds, and fail-fast on, so that the first failing step fails
# its leg and the run, and GitHub cancels the other legs; beside them, on
# Linux, the jobs that check what lib/'s tests miss, which would otherwise
# make the run as long again (issue 192); after them, on Linux, Cutter's
# version workflow, the release's files, and the release.
class WorkflowLayoutTest < Minitest::Test
  CI = YAML.load_file(File.expand_path("../.github/workflows/ci.yml", __dir__), aliases: true)
  KINDS = { "ubuntu-24.04" => "Linux", "ubuntu-24.04-arm" => "Linux", "macos-26" => "macOS", "windows-latest" => "Windows", "windows-11-arm" => "Windows" }.freeze

  def jobs = CI.fetch("jobs")
  def legs = jobs.dig("check", "strategy", "matrix", "include")

  # A leg the plan calls for nothing runs on Linux (requirement 17).
  def test_the_checks_are_one_matrix_with_a_leg_on_each_kind_of_runner_and_fail_fast_on
    check = jobs.fetch("check")

    assert_equal KINDS.keys.sort, legs.map { |leg| leg.fetch("os") }.sort
    assert_equal "${{ contains(fromJSON(needs.plan.outputs.idle), matrix.leg) && 'ubuntu-24.04' || matrix.os }}", check.fetch("runs-on")
    assert check.dig("strategy", "fail-fast")
    assert_equal "plan", check["needs"], "a leg waits for the plan alone, and no leg can wait for another"
  end

  # A move of the Ruby Fledge releases with rebuilds and retests what a
  # scheduled full run would, so no run of ci.yml, or of ruby/spec's
  # comparison, is scheduled (issue 307, requirement 7).
  def test_no_full_run_is_scheduled
    %w[ci.yml ruby-spec.yml].each do |file|
      on = YAML.load_file(File.expand_path("../.github/workflows/#{file}", __dir__), aliases: true).fetch(true)

      refute_includes on.keys, "schedule", file
    end
  end

  def test_the_plan_comes_first_on_linux
    plan = jobs.fetch("plan")

    assert_nil plan["needs"]
    assert_equal "ubuntu-24.04", plan.fetch("runs-on")
    assert_equal "ruby tasks/ci_plan.rb plan", plan.fetch("steps").last.fetch("run")
  end

  # The plan runs on a prebuilt Ruby of the line mise.toml pins, as
  # setup-ruby names it, since every leg waits for the plan (#351).
  def test_the_plan_takes_a_prebuilt_ruby_of_the_line_mise_toml_pins
    steps = jobs.dig("plan", "steps")
    pin = steps.find { |step| step["id"] == "pin" }
    setup = steps.find { |step| step["uses"].to_s.start_with?("ruby/setup-ruby@") }

    refute(steps.any? { |step| step["uses"].to_s.start_with?("jdx/mise-action@") }, "the plan installs no tool with mise")
    assert_includes pin.fetch("run"), ".github/scripts/ruby-pin.sh"
    assert_equal "${{ steps.pin.outputs.ruby }}", setup.dig("with", "ruby-version")
    assert_equal "none", setup.dig("with", "bundler")
  end

  # A leg takes a prebuilt Ruby of the line mise.toml pins from
  # setup-ruby (#353): every leg but a checking Windows leg, which takes
  # RubyInstaller's build from mise. mise installs no ruby on any leg.
  def test_each_leg_takes_a_prebuilt_ruby_and_mise_compiles_none
    check = jobs.fetch("check")
    steps = check.fetch("steps")
    setup = steps.find { |step| step["uses"].to_s.start_with?("ruby/setup-ruby@") }
    pin = steps.find { |step| step["id"] == "pin" }
    wanted = "matrix.system != 'Windows' || steps.plan.outputs.works != 'true'"

    assert_equal "${{ steps.pin.outputs.ruby }}", setup.dig("with", "ruby-version")
    assert_includes pin.fetch("run"), ".github/scripts/ruby-pin.sh"
    assert_equal [wanted, wanted], [setup["if"], pin["if"]]
    assert_equal "ruby", check.dig("env", "MISE_DISABLE_TOOLS")
    legs.each { |leg| refute_includes leg.fetch("mise").split, "ruby", leg.fetch("leg") }
  end

  # release-files takes setup-ruby's Ruby too, and installs nothing with
  # mise (#353).
  def test_release_files_takes_a_prebuilt_ruby_and_no_mise
    steps = jobs.dig("release-files", "steps")
    setup = steps.find { |step| step["uses"].to_s.start_with?("ruby/setup-ruby@") }
    pin = steps.find { |step| step["id"] == "pin" }

    refute(steps.any? { |step| step["uses"].to_s.start_with?("jdx/mise-action@") || step["run"].to_s.include?("mise-install.sh") })
    assert_equal "${{ steps.pin.outputs.ruby }}", setup.dig("with", "ruby-version")
    assert_includes pin.fetch("run"), ".github/scripts/ruby-pin.sh"
  end

  # An idle leg hands on runtimes with Ruby alone.
  def test_an_idle_leg_installs_no_tool_with_mise
    mise_steps = jobs.dig("check", "steps").select do |step|
      step["uses"].to_s.start_with?("jdx/mise-action@") || step["run"].to_s.include?("mise-install.sh")
    end

    assert_equal 3, mise_steps.size
    mise_steps.each { |step| assert_equal "steps.plan.outputs.works == 'true'", step["if"], step["name"] }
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

  # The check of what lib's tests miss runs beside the legs, which take
  # as long as it does (tasks/misses.rb).
  def test_the_misses_jobs_run_beside_the_legs_on_linux
    assert_equal "plan", jobs.dig("misses", "needs")
    assert_equal %w[plan misses], jobs.dig("misses-group", "needs")
    %w[misses misses-group].each { |name| assert_equal "ubuntu-24.04", jobs.dig(name, "runs-on"), name }
  end

  def test_every_other_job_comes_after_the_legs_on_linux
    (jobs.keys - %w[plan check misses misses-group]).each do |name|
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
    ["Run the gate", "Build the ${{ matrix.platform }} runtime"],
    ["Give the run the ${{ matrix.platform }} runtime", "Check the license audit, release assets, and SBOM of x86_64-linux"],
    ["Check the license audit, release assets, and SBOM of x86_64-linux", "Run the tests"],
    ["Run ruby/spec in the built app (${{ matrix.platform }})", "Run the tests"],
    ["Run the tests", "Build the ios runtime"],
    ["Run the iOS integration tests", "Build the apps whose files changed"],
    ["Build the apps whose files changed", "Replace libcrypt in hello"],
    ["Install windowed_app's MSIX packages", "Run the tests"],
    ["Install windowed_app's .deb", "Replace libcrypt in hello"],
    ["Write test/fixtures/mobile_app's Android project", "Build the phone apps whose files changed with fledge ios project"],
    ["Build the phone apps whose files changed with fledge ios project", "Run ruby/spec in the app in the iOS Simulator"],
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
    spec = steps.each_index.select { |index| steps[index]["run"].to_s.match?(%r{ruby tasks/ruby_spec\.rb "\$PLATFORM"\z}) }
    tests = steps.index { |step| step["name"].to_s.start_with?("Run the tests") }
    emulator = steps.rindex { |step| step["name"].to_s.include?("on the emulator") }

    assert_equal 2, spec.size
    early, late = spec
    assert_includes steps[early]["if"], "matrix.system != 'Linux'"
    assert_operator early, :<, tests
    assert_includes steps[late]["if"], "matrix.system == 'Linux'"
    assert_operator late, :>, emulator
  end

  # The APKs and bundles are built once a run and installed on both
  # emulators (issue 307, requirement 16): the phone apps and ruby/spec's
  # app before either starts, and the device's integration tests' apps by
  # whichever emulator's run asks first, in the one folder both name.
  def test_both_emulators_install_what_one_build_made
    require_relative "../tasks/parallel_runs"
    steps = jobs.dig("check", "steps")
    emulators = steps.select { |step| step["uses"].to_s.start_with?("ReactiveCircus/android-emulator-runner@") }
    folders = emulators.map { |step| step.dig("env", ParallelRuns::BUILDS) }

    assert_equal 2, emulators.size
    assert_equal ["${{ runner.temp }}/android-builds"], folders.uniq
    emulators.each { |step| refute_includes step.dig("with", "script"), "android-build", step.fetch("name") }
    assert_includes steps.find { |step| step["id"] == "android" }.fetch("run"), '"$RUNNER_TEMP/android-builds"'
  end

  # tasks/ci_plan.rb plans for each leg by its name.
  def test_the_plan_knows_every_leg
    require_relative "../tasks/ci_plan"

    assert_equal CIPlan::LEGS.keys.sort, legs.map { |leg| leg.fetch("leg") }.sort
  end
end
