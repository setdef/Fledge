# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# mutation.yml tries every file of lib/ each day, in PARTS parts at once
# (tasks/mutation.rb --shard I/N). A part missing from the matrix leaves
# its files untried, and one beyond PARTS is no part (Mutation::Scope#shard
# refuses it), so the matrix, the count the command line takes, and the
# name of each job agree.
class WorkflowMutationTest < Minitest::Test
  WORKFLOW = YAML.safe_load_file(File.join(__dir__, "..", ".github", "workflows", "mutation.yml"), aliases: true)
  JOB = WORKFLOW.fetch("jobs").fetch("part")

  def test_the_matrix_lists_every_part_once
    parts = Integer(WORKFLOW.fetch("env").fetch("PARTS"))

    assert_equal (1..parts).to_a, JOB.dig("strategy", "matrix", "part")
    assert_equal "Part ${{ matrix.part }} of #{parts}", JOB.fetch("name")
  end

  def test_each_job_runs_its_part_of_the_count_the_workflow_names
    step = JOB.fetch("steps").find { |candidate| candidate["run"].to_s.include?("tasks/mutation.rb") }

    assert_equal %(bundle exec ruby tasks/mutation.rb --shard "$PART/$PARTS" --out "tmp/mutation/part-$PART.json"), step.fetch("run")
    assert_equal "${{ matrix.part }}", step.dig("env", "PART")
  end

  def test_a_part_that_fails_leaves_the_others_running_and_keeps_its_report
    assert_equal false, JOB.dig("strategy", "fail-fast")
    upload = JOB.fetch("steps").find { |candidate| candidate["uses"].to_s.start_with?("actions/upload-artifact@") }

    assert_equal "always()", upload.fetch("if")
    assert_equal "tmp/mutation/part-${{ matrix.part }}.json", upload.dig("with", "path")
  end

  def test_the_run_is_of_trunk_whatever_branch_the_schedule_starts_from
    checkout = JOB.fetch("steps").find { |candidate| candidate["uses"].to_s.start_with?("actions/checkout@") }

    assert_equal "trunk", checkout.dig("with", "ref")
  end
end
