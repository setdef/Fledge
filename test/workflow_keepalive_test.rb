# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# How each scheduled workflow keeps itself enabled. GitHub disables a
# public repository's scheduled workflows after 60 days with no activity
# in it, and a disabled schedule fails no run. liskin/gh-workflow-keepalive
# is a single step that enables the workflow it runs in again, so every
# workflow with a schedule runs it, on its schedule only, with no right
# but the one that step needs.
class WorkflowKeepaliveTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # Scheduled workflows whose passing run commits to trunk, so that the
  # repository is active through that work and they need no action.
  COMMITTING = %w[ruby-master.yml].freeze

  # The action at the commit of its v1.2.1 tag, which the comment on the
  # step names.
  ACTION = "liskin/gh-workflow-keepalive@f72ff1a1336129f29bf0166c0fd0ca6cf1bcb38c"

  def test_every_scheduled_workflow_runs_the_action_on_its_schedule_with_no_right_but_actions_write
    scheduled = workflows.select { |file, workflow| triggers(workflow).key?("schedule") && !COMMITTING.include?(file) }

    assert_includes scheduled.keys, "pin-watch.yml"
    assert_operator scheduled.size, :>=, 6
    scheduled.each do |file, workflow|
      jobs = keepalive_jobs(workflow)

      assert_equal 1, jobs.size, "#{file} runs the action in #{jobs.size} jobs"
      job = jobs.first
      assert_equal({ "actions" => "write" }, job["permissions"], file)
      assert_equal "ubuntu-24.04", job["runs-on"], file
      if triggers(workflow).key?("workflow_call")
        assert_nil job["if"], "#{file}: a job skipped in its caller's run keeps Cutter from releasing that run's commit"
        assert_equal [{ "if" => "github.event_name == 'schedule'", "uses" => ACTION }], job["steps"], file
      else
        assert_equal "github.event_name == 'schedule'", job["if"], file
        assert_equal [{ "uses" => ACTION }], job["steps"], file
      end
    end
  end

  def test_an_unscheduled_workflow_does_not_run_the_action
    workflows.reject { |_, workflow| triggers(workflow).key?("schedule") }.each do |file, workflow|
      assert_empty keepalive_jobs(workflow), file
    end
  end

  # A workflow that commits when it passes keeps the repository active
  # itself: its commit job writes to the repository, and it runs no
  # action.
  def test_a_scheduled_workflow_that_commits_when_it_passes_runs_no_action
    COMMITTING.each do |file|
      workflow = workflows.fetch(file)

      assert triggers(workflow).key?("schedule"), file
      assert_empty keepalive_jobs(workflow), file
      assert(workflow.fetch("jobs").values.any? { |job| job.dig("permissions", "contents") == "write" }, "#{file} commits nothing")
    end
  end

  # A called workflow can only lower the permissions its caller grants
  # (GitHub's documentation of reusable workflows), so a job that calls a
  # scheduled workflow grants the right its keepalive job asks for.
  def test_a_caller_of_a_scheduled_reusable_workflow_grants_the_right_the_action_asks_for
    reusable = workflows.select { |_, workflow| triggers(workflow).key?("schedule") && triggers(workflow).key?("workflow_call") }.keys

    refute_empty reusable
    workflows.each do |file, workflow|
      workflow.fetch("jobs").each do |name, job|
        next unless reusable.include?(File.basename(job["uses"].to_s))

        assert_equal "write", job.dig("permissions", "actions"), "#{file}: #{name} calls #{job['uses']}, whose keepalive job asks for actions: write"
      end
    end
  end

  private def workflows
    Dir.glob(".github/workflows/*.yml", base: ROOT).sort.to_h do |path|
      [File.basename(path), YAML.load_file(File.join(ROOT, path), aliases: true)]
    end
  end

  # YAML reads the key on as true.
  private def triggers(workflow) = workflow.fetch(true) { workflow["on"] }

  private def keepalive_jobs(workflow)
    workflow.fetch("jobs").values.select do |job|
      job.fetch("steps", []).any? { |step| step["uses"].to_s.start_with?("liskin/gh-workflow-keepalive@") }
    end
  end
end
