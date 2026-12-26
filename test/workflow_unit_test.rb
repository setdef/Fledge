# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "yaml"
require_relative "../tasks/ci_plan"

# Which systems a push's unit tests run on soon after it: fast.yml's, and
# those whose workflows call unit.yml.
class WorkflowUnitTest < Minitest::Test
  WORKFLOWS = File.expand_path("../.github/workflows", __dir__)

  # The platforms fast.yml's jobs run the unit tests on, by runner.
  FAST = { "ubuntu-24.04" => "x86_64-linux", "windows-latest" => "x64-mingw-ucrt" }.freeze

  # A platform that ci.yml alone tested would show a broken unit test only
  # once a full run reached it (issue 656).
  def test_the_unit_tests_of_every_platform_run_in_one_of_the_workflows
    fast = jobs("fast.yml").values.select { |job| runs(job).include?("rake test") }.map { |job| FAST.fetch(job.fetch("runs-on")) }
    called = systems.values.flat_map { |inputs| inputs.values_at("platform", "musl") }.compact

    assert_equal CIPlan::LEGS.values.flatten.grep(/\Aunit-/).map { |check| check.delete_prefix("unit-") }.sort, [*fast, *called].sort
  end

  # The runners a burst of pushes may hold: of the 11 that trunk's runs
  # may hold at once beside fast.yml's, 3 of them Macs, ci.yml takes the
  # rest.
  def test_they_hold_four_runners_at_once_one_of_them_a_mac
    assert_equal 4, systems.size
    assert_equal 1, systems.values.count { |inputs| inputs.fetch("os").start_with?("macos-") }
  end

  # A run is red only once all its jobs have ended, so with the systems in one
  # run, a Mac that GitHub didn't give held back every other system's.
  def test_each_system_has_runs_of_its_own_which_wait_for_that_system_alone
    names = systems.keys.map do |file|
      assert_equal({ "group" => "${{ github.workflow }}-${{ github.ref }}", "cancel-in-progress" => false }, workflow(file).fetch("concurrency"), file)
      assert_equal 1, jobs(file).size, file
      workflow(file).fetch("name")
    end

    assert_equal names, names.uniq
    assert_empty names - workflow("runnerless.yml").dig(true, "workflow_run", "workflows")
  end

  # A job looks for its last pass by the name GitHub gives it.
  def test_each_job_of_fast_that_fails_asks_for_the_commits_since_a_job_of_its_name_passed
    jobs("fast.yml").each_value do |job|
      assert_equal ["ruby", "tasks/suspects.rb", "fast.yml", job.fetch("name")], suspects(job).scan(/"[^"]*"|\S+/).map { |word| word.delete('"') }
    end
  end

  # In a called workflow, that name is the calling job's and then its own, and
  # the workflow whose runs GitHub lists is the calling one.
  def test_a_failed_job_of_a_system_asks_for_the_runs_of_the_workflow_that_called_it
    called = jobs("unit.yml").values.first
    asked, status = Open3.capture2({ "GITHUB_WORKFLOW_REF" => "setdef/Fledge/.github/workflows/unit-macos.yml@refs/heads/trunk" }, "bash", "-c", "ruby() { printf '%s\\n' \"$@\"; }\n#{suspects(called)}")

    assert_predicate status, :success?
    assert_equal ["tasks/suspects.rb", "unit-macos.yml", "unit / #{called.fetch('name')}"], asked.lines(chomp: true)
    assert_equal ["unit"], systems.keys.flat_map { |file| jobs(file).keys }.uniq
  end

  # Each workflow that calls unit.yml, and what it gives it.
  private def systems
    @systems ||= Dir.children(WORKFLOWS).sort.filter_map do |file|
      job = jobs(file).values.find { |each| each["uses"] == "./.github/workflows/unit.yml" }
      [file, job.fetch("with")] if job
    end.to_h
  end

  private def suspects(job) = job.fetch("steps").filter_map { |step| step["run"] }.find { |run| run.include?("tasks/suspects.rb") }

  private def runs(job) = job.fetch("steps").filter_map { |step| step["run"] }.join("\n")

  private def jobs(file) = workflow(file).fetch("jobs")

  private def workflow(file) = YAML.load_file(File.join(WORKFLOWS, file), aliases: true)
end
