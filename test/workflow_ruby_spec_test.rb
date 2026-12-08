# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# ruby-spec.yml runs only by hand, on the runtimes of the newest commit on
# trunk with a green run of ci.yml. ci.yml's legs run ruby/spec's
# comparisons themselves, each on its own runtime (tasks/ci_plan.rb says
# when), so no workflow calls it, and nothing in it reads a caller's inputs.
class WorkflowRubySpecTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  WORKFLOW = YAML.load_file(File.join(ROOT, ".github/workflows/ruby-spec.yml"), aliases: true)

  def test_ci_runs_the_comparisons_in_its_legs_and_no_workflow_calls_it
    ci = YAML.load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true)
    runs = ci.dig("jobs", "check", "steps").filter_map { |step| step["run"] }
    calls = Dir[File.join(ROOT, ".github", "workflows", "*.yml")].flat_map do |path|
      YAML.load_file(path, aliases: true).fetch("jobs").values.filter_map { |job| job["uses"] }
    end

    assert(calls.none? { |uses| uses.include?("ruby-spec.yml") })
    assert(runs.any? { |run| run.include?("tasks/ruby_spec.rb") })
  end

  def test_it_runs_by_hand_alone_and_reads_no_inputs_a_caller_would_give
    assert_equal ["workflow_dispatch"], WORKFLOW.fetch(true).keys
    refute_match(/\binputs\./, File.read(File.join(ROOT, ".github/workflows/ruby-spec.yml")))
  end

  def test_a_failed_step_cancels_no_run
    steps = WORKFLOW.fetch("jobs").values.flat_map { |job| job.fetch("steps", []) }

    assert(steps.none? { |step| step["uses"].to_s.start_with?("actions/github-script@") })
    assert_equal "read", WORKFLOW.dig("permissions", "actions")
  end
end
