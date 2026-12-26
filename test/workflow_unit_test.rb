# frozen_string_literal: true

require_relative "test_helper"
require "yaml"
require_relative "../tasks/ci_plan"

# Which systems a push's unit tests run on soon after it: fast.yml's, and
# those of unit.yml, whose runs replace one another while they wait.
class WorkflowUnitTest < Minitest::Test
  WORKFLOWS = File.expand_path("../.github/workflows", __dir__)

  # The platforms fast.yml's jobs run the unit tests on, by runner.
  FAST = { "ubuntu-24.04" => "x86_64-linux", "windows-latest" => "x64-mingw-ucrt" }.freeze

  # A platform that ci.yml alone tested would show a broken unit test only
  # once a full run reached it (issue 656).
  def test_the_unit_tests_of_every_platform_run_in_one_of_the_two
    fast = jobs("fast.yml").values.select { |job| runs(job).include?("rake test") }.map { |job| FAST.fetch(job.fetch("runs-on")) }
    legs = matrix.flat_map { |leg| leg.values_at("platform", "musl") }.compact
    alpine = runs(jobs("unit.yml").fetch("alpine"))[/run-alpine-checks\.sh (\S+)/, 1]

    assert_equal CIPlan::LEGS.values.flatten.grep(/\Aunit-/).map { |check| check.delete_prefix("unit-") }.sort, [*fast, *legs, alpine].sort
  end

  # The runners a burst of pushes may hold: of the 11 that trunk's runs
  # may hold at once beside fast.yml's, 3 of them Macs, ci.yml takes the
  # rest.
  def test_a_run_holds_four_runners_one_of_them_a_mac_and_one_run_goes_at_a_time
    assert_equal 4, matrix.size + (jobs("unit.yml").size - 1)
    assert_equal 1, matrix.count { |leg| leg.fetch("os").start_with?("macos-") }
    assert_equal({ "group" => "${{ github.workflow }}-${{ github.ref }}", "cancel-in-progress" => false }, workflow("unit.yml").fetch("concurrency"))
  end

  # A job looks for its last pass by the name GitHub gives it.
  def test_each_job_that_fails_asks_for_the_commits_since_a_job_of_its_name_passed
    %w[fast.yml unit.yml].each do |file|
      jobs(file).each_value do |job|
        step = job.fetch("steps").find { |each| each["run"].to_s.include?("tasks/suspects.rb") }
        script = step.fetch("run").sub("$JOB", step.dig("env", "JOB").to_s)

        assert_equal ["ruby", "tasks/suspects.rb", file, job.fetch("name")], script.scan(/"[^"]*"|\S+/).map { |word| word.delete('"') }
      end
    end
  end

  private def matrix = jobs("unit.yml").fetch("unit").dig("strategy", "matrix", "include")

  private def runs(job) = job.fetch("steps").filter_map { |step| step["run"] }.join("\n")

  private def jobs(file) = workflow(file).fetch("jobs")

  private def workflow(file) = YAML.load_file(File.join(WORKFLOWS, file), aliases: true)
end
