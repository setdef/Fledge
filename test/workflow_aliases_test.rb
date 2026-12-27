# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# `cutter connect` reads each workflow that calls Cutter's with
# Psych.safe_load, which refuses a YAML alias, and sets nothing up from a
# workflow it can't read. GitHub runs such a workflow, so no run of CI
# shows the difference.
class WorkflowAliasesTest < Minitest::Test
  WORKFLOWS = File.expand_path("../.github/workflows", __dir__)

  def test_no_workflow_that_calls_cutter_has_an_alias
    calling = Dir.glob(File.join(WORKFLOWS, "*.yml")).select { |path| File.read(path).include?("uses: setdef/Cutter/") }

    refute_empty calling
    calling.each { |path| YAML.safe_load_file(path) }
  end

  # The steps repeat their environment and script, since an alias can't.
  def test_the_two_android_emulators_run_the_same_checks
    steps = YAML.safe_load_file(File.join(WORKFLOWS, "ci.yml")).dig("jobs", "check", "steps")
    emulators = steps.select { |step| step["uses"].to_s.start_with?("ReactiveCircus/android-emulator-runner@") }

    assert_equal 2, emulators.size
    assert_equal 1, emulators.map { |step| [step.fetch("env"), step.fetch("with").fetch("script")] }.uniq.size
  end
end
