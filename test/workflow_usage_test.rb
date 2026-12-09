# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# test/integration/command_line_contract_test.rb fails where usage is not
# installed, so each leg of ci.yml, which runs every integration test,
# must have mise install usage. A leg that installs everything mise.toml
# pins names no tools; one that names tools must name usage.
class WorkflowUsageTest < Minitest::Test
  WORKFLOW = YAML.safe_load_file(File.expand_path("../.github/workflows/ci.yml", __dir__), aliases: true)

  def test_every_leg_installs_usage
    job = WORKFLOW.dig("jobs", "check")
    installs = job.fetch("steps").select { |step| step["run"].to_s.include?(".github/scripts/mise-install.sh") }

    assert_equal 1, installs.size, "a leg installs its tools with one step"
    # An idle leg runs no test, and installs nothing with mise.
    assert_equal "${{ matrix.mise }}", installs.first.dig("env", "TOOLS")
    assert_equal "steps.plan.outputs.works == 'true'", installs.first["if"]
    job.dig("strategy", "matrix", "include").each do |leg|
      tools = leg.fetch("mise").split

      assert(tools.empty? || tools.include?("usage"), "#{leg.fetch('leg')} installs #{leg.fetch('mise').inspect} without usage")
    end
  end
end
