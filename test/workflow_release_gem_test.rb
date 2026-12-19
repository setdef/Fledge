# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# A release publishes no gem: Fledge is installed as its app, as setdef's
# other apps built with Fledge are.
class WorkflowReleaseGemTest < Minitest::Test
  CI = File.expand_path("../.github/workflows/ci.yml", __dir__)

  def test_the_release_files_job_builds_no_gem_and_gathers_none
    runs = YAML.safe_load_file(CI, aliases: true).dig("jobs", "release-files", "steps").map { |step| step["run"].to_s }
    gather = runs.find { |run| run.include?("tasks/release_files.rb") }

    assert_empty runs.grep(/\bgem build\b/)
    assert_includes gather, 'ruby tasks/release_files.rb "$RUNNER_TEMP/runtimes" docs/reference/licensing.md "$RUNNER_TEMP/release"'
  end
end
