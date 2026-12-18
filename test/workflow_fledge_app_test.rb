# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# How ci.yml's legs build Fledge as an app and test it when the plan says
# so (tasks/ci_plan.rb, fledge-app), on each glibc Linux, macOS, and
# Windows runner and, in Alpine, for each musl Linux platform, and give
# the run each app's archive as an artifact of its own, which the release
# publishes (issue 513).
class WorkflowFledgeAppTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  CI = YAML.load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true)
  PLANNED = "steps.plan.outputs.fledge-app == 'true'"

  def steps = CI.dig("jobs", "check", "steps")
  def named(prefix) = steps.select { |step| step["name"].to_s.start_with?(prefix) }

  def test_a_leg_builds_and_tests_the_app_on_its_default_runtime_and_keeps_it
    build = named("Build Fledge as an app").first

    assert_equal PLANNED, build.fetch("if")
    assert_equal "bundle exec ruby -Itest test/integration/fledge_app_test.rb --verbose", build.fetch("run")
    assert_equal "${{ runner.temp }}/runtimes/${{ matrix.platform }}", build.dig("env", "FLEDGE_RUNTIME_DIR")
    assert_equal "1", build.dig("env", "FLEDGE_REQUIRE_RUNTIME")
    assert_equal "${{ runner.temp }}/fledge-app/${{ matrix.platform }}", build.dig("env", "FLEDGE_APP_OUT")
  end

  def test_each_platforms_app_is_an_artifact_of_its_own_after_it_was_tested
    uploads = named("Give the run the Fledge app")

    assert_equal ["fledge-app-${{ matrix.platform }}", "fledge-app-${{ matrix.musl }}"], uploads.map { |step| step.dig("with", "name") }
    uploads.each do |step|
      assert_includes step.fetch("if"), PLANNED
      assert_equal "error", step.dig("with", "if-no-files-found")
    end
    assert_operator steps.index(named("Build Fledge as an app").first), :<, steps.index(uploads.first)
    assert_operator steps.index(named("Run the tests, check parity, and run ruby/spec in Alpine").first), :<, steps.index(uploads.last)
  end

  def test_alpine_builds_the_musl_app_into_the_folder_the_upload_reads
    alpine = named("Run the tests, check parity, and run ruby/spec in Alpine").first

    assert_includes alpine.fetch("if"), PLANNED
    assert_equal "${{ steps.plan.outputs.fledge-app == 'true' && '/fledge-app' || '' }}", alpine.dig("env", "FLEDGE_APP_OUT")
    assert_includes alpine.fetch("run"), %(-v "$RUNNER_TEMP/fledge-app/$MUSL:/fledge-app")
    assert_includes alpine.fetch("run"), "-e FLEDGE_APP_OUT"
    assert_includes named("Give the run the Fledge app").last.dig("with", "path"), "${{ runner.temp }}/fledge-app/${{ matrix.musl }}/"
  end

  # A run Cutter releases from publishes the app of every desktop platform,
  # which every leg builds there; any other run gathers none, since a leg
  # may not have built its app.
  def test_the_release_gathers_the_apps_only_in_a_run_cutter_releases_from
    plan = CI.dig("jobs", "plan")
    files = CI.dig("jobs", "release-files")
    take = files.fetch("steps").find { |step| step.dig("with", "pattern") == "fledge-app-*" }
    gather = files.fetch("steps").find { |step| step["run"].to_s.include?("tasks/release_files.rb") }

    assert_equal "${{ steps.plan.outputs.release }}", plan.dig("outputs", "release")
    assert_equal "needs.plan.outputs.release == 'true'", take.fetch("if")
    assert_equal "${{ runner.temp }}/apps", take.dig("with", "path")
    assert take.dig("with", "merge-multiple")
    assert_equal "${{ needs.plan.outputs.release }}", gather.dig("env", "RELEASE")
    assert_includes gather.fetch("run"), %(if [ "$RELEASE" = true ]; then apps=("$RUNNER_TEMP/apps"); fi)
    assert_includes gather.fetch("run"), %("$RUNNER_TEMP/release" "${apps[@]}")
  end

  # A version commit's run works on every leg to build the app, and the
  # gate, which only checks, stays off there.
  def test_the_gate_runs_where_the_plan_says_it_does
    assert_equal "steps.plan.outputs.gate == 'true'", named("Run the gate").first.fetch("if")
  end
end
