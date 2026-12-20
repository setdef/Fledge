# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# How trunk's licensing record keeps up with the runtimes: each run of
# ci.yml writes it from the runtimes it built or took, and fails only when
# a runtime breaks Outfit's licensing rulings or the page can't be written, never
# because trunk's copy is behind; once a run on trunk passed,
# licensing-record.yml pushes what that run wrote.
class WorkflowLicensingRecordTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def ci = workflow("ci.yml")

  def test_no_step_of_ci_compares_trunks_record_with_the_runtimes
    runs = ci.fetch("jobs").values.flat_map { |each| each.fetch("steps", []) }.filter_map { |step| step["run"] }

    refute(runs.any? { |run| run.include?("licensing_page.rb --check") })
    refute ci.fetch("jobs").key?("licensing-page")
  end

  private def workflow(name)
    YAML.load_file(File.join(ROOT, ".github", "workflows", name), aliases: true)
  end
end
