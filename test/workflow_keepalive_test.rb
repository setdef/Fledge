# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# No workflow keeps itself enabled with liskin/gh-workflow-keepalive. A
# job that only enables its own workflow commits nothing a run proved,
# and nothing shows that such a call counts as the repository activity
# that keeps GitHub from disabling a scheduled workflow.
class WorkflowKeepaliveTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def test_no_workflow_runs_the_keepalive_action
    workflows.each do |file, workflow|
      steps = workflow.fetch("jobs").values.flat_map { |job| job.fetch("steps", []) }

      assert_empty steps.select { |step| step["uses"].to_s.start_with?("liskin/gh-workflow-keepalive@") }, file
    end
  end

  private def workflows
    Dir.glob(".github/workflows/*.yml", base: ROOT).sort.to_h do |path|
      [File.basename(path), YAML.load_file(File.join(ROOT, path), aliases: true)]
    end
  end
end
