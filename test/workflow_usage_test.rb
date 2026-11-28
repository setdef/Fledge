# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "test_helper"
require "yaml"

# test/integration/command_line_contract_test.rb fails where usage is not
# installed, so each job of ci.yml that runs every integration test must
# have mise install usage. A job that installs everything mise.toml pins
# has no install_args; one that names tools must name usage.
class WorkflowUsageTest < Minitest::Test
  WORKFLOW = YAML.safe_load_file(File.expand_path("../.github/workflows/ci.yml", __dir__), aliases: true)

  def test_every_job_that_runs_every_test_installs_usage
    running = WORKFLOW.fetch("jobs").select { |_, job| job.fetch("steps", []).any? { |step| step["run"].to_s.match?(/^\s*bundle exec rake test:all\s*$/) } }

    refute_empty running
    running.each do |name, job|
      installs = job.fetch("steps").select { |step| step["uses"].to_s.start_with?("jdx/mise-action") }
      assert_equal 1, installs.size, "#{name} installs its tools with one mise-action step"
      arguments = installs.first.dig("with", "install_args")
      tools = arguments.to_s.split
      assert(tools.empty? || tools.include?("usage") || tools == ["${{", "matrix.mise", "}}"], "#{name} installs #{arguments.inspect} without usage")
    end
  end

  # The Windows jobs name their tools in the matrix, so the matrix must.
  def test_the_windows_tests_matrix_names_usage
    matrix = WORKFLOW.dig("jobs", "test-windows", "strategy", "matrix", "include")

    assert(matrix.all? { |entry| entry.fetch("mise").split.include?("usage") })
  end
end
