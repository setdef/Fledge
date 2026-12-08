# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# ruby-spec.yml takes the runtimes of the run that calls it, and trunk's
# newest passing run's only when it runs by itself, by hand.
# A called workflow sees the caller's event, and ci.yml runs that cut.yml
# and the build cop dispatch are workflow_dispatch events: choosing by the
# event sent those runs' ruby/spec jobs to an older runtime, whose file
# name a release's version did not match.
class WorkflowRubySpecTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  WORKFLOW = YAML.load_file(File.join(ROOT, ".github/workflows/ruby-spec.yml"), aliases: true)

  def test_the_plan_tells_a_run_by_itself_by_the_workflow_name_which_a_caller_does_not_share
    assert_equal "ruby/spec", WORKFLOW.fetch("name")
    assert_equal "${{ github.workflow == 'ruby/spec' }}", plan_step.dig("env", "BY_ITSELF")
  end

  def test_the_plan_takes_trunks_runtimes_only_for_a_run_by_itself_never_by_the_event
    script = plan_step.fetch("run")

    assert_includes script, 'if [ "$BY_ITSELF" = true ]; then'
    refute_match(/GITHUB_EVENT_NAME/, script, "the event is the caller's, so it cannot say whether this workflow was called")
  end

  # ci.yml's legs run ruby/spec's comparisons themselves, each on its own
  # runtime (tasks/ci_plan.rb says when), so a run of ci.yml calls this
  # workflow no more, and it runs only by hand.
  def test_ci_runs_the_comparisons_in_its_legs_and_calls_it_no_more
    ci = YAML.load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true)
    runs = ci.dig("jobs", "check", "steps").filter_map { |step| step["run"] }

    assert(ci.fetch("jobs").values.none? { |job| job["uses"].to_s.include?("ruby-spec.yml") })
    assert(runs.any? { |run| run.include?("tasks/ruby_spec.rb") })
  end

  private def plan_step = WORKFLOW.dig("jobs", "plan", "steps").find { |step| step["id"] == "plan" }
end
