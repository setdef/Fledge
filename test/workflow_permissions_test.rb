# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# A run whose called workflow asks for more than its caller grants ends in
# startup_failure with no jobs (issue 341): v0.18.0's tag started
# release.yml, whose job installed granted contents: read to installed.yml,
# one of whose jobs asks for actions: read. So a job that calls a workflow
# of this repository grants at least every permission that any job of that
# workflow asks for.
class WorkflowPermissionsTest < Minitest::Test
  WORKFLOWS = File.expand_path("../.github/workflows", __dir__)
  LEVELS = { "none" => 0, "read" => 1, "write" => 2 }.freeze

  def test_every_caller_grants_what_the_called_workflows_jobs_ask_for
    callers = 0
    each_workflow do |file, workflow|
      workflow.fetch("jobs").each do |name, job|
        next unless job["uses"]&.start_with?("./.github/workflows/")

        callers += 1
        granted = job["permissions"] || workflow["permissions"] || {}
        asked(job.fetch("uses")).each do |permission, level|
          given = granted.fetch(permission, "none")

          assert_operator LEVELS.fetch(given), :>=, LEVELS.fetch(level),
            "#{file}'s job #{name} grants #{permission}: #{given}, and #{job['uses']} asks for #{level}"
        end
      end
    end

    assert_operator callers, :>, 0
  end

  private def each_workflow
    Dir.glob(File.join(WORKFLOWS, "*.yml")).each do |path|
      yield File.basename(path), YAML.safe_load_file(path, aliases: true)
    end
  end

  # The most each permission is asked for by any job of the called
  # workflow, a job's own permissions replacing the workflow's.
  private def asked(uses)
    workflow = YAML.safe_load_file(File.join(WORKFLOWS, File.basename(uses)), aliases: true)
    workflow.fetch("jobs").values.each_with_object({}) do |job, most|
      (job["permissions"] || workflow["permissions"] || {}).each do |permission, level|
        most[permission] = level if LEVELS.fetch(level) > LEVELS.fetch(most.fetch(permission, "none"))
      end
    end
  end
end
