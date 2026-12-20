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
end
