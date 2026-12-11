# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# How long ci.yml keeps what a run uploads. What a later workflow reads from a
# run is kept longer than what only the run's own jobs read, which is
# kept three days, long enough to run a failed job again over a weekend.
# The runtimes are kept ninety days, the longest a public repository's
# setting allows, since a later run whose files have not changed takes
# them from the run that built them. The licensing
# record, which licensing-record.yml takes from a run once it has passed,
# or days later when someone runs that job again, a failed leg's logs, and
# ruby/spec's reports are kept two weeks.
# The record that a check passed is kept ninety days, as long as the
# runtimes a later run takes with it (tasks/passed_steps.rb).
class WorkflowRetentionTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # What a later run of ci.yml downloads from the run that built it.
  REUSED = { "runtime-" => ".github/actions/runtime/action.yml" }.freeze

  # What licensing-record.yml downloads from a ci.yml run that passed.
  READ_LATER = { "licensing-record" => ".github/workflows/licensing-record.yml" }.freeze

  # A failed leg's logs and ruby/spec's reports, which a person reads,
  # perhaps days on.
  LOGS = %w[logs- ruby-spec-].freeze

  # The record that a check passed, which later runs read
  # (.github/actions/passed).
  PASSED = "${{ inputs.marker }}"

  def test_the_licensing_record_and_the_runtime_logs_are_kept_two_weeks
    READ_LATER.each do |name, reader|
      assert_includes File.read(File.join(ROOT, reader)), name, "#{reader} no longer reads #{name}: move it to three days"
    end
    later = uploads.select { |name, _| [*READ_LATER.keys, *LOGS].any? { |prefix| name.start_with?(prefix) } }

    refute_empty later
    later.each { |name, days| assert_equal 14, days, "#{name} is kept #{days.inspect} days" }
  end

  def test_the_record_that_a_check_passed_is_kept_ninety_days
    assert_equal [[PASSED, 90]], uploads.select { |name, _| name == PASSED }
  end

  def test_the_runtimes_a_later_run_takes_are_kept_ninety_days
    REUSED.each do |name, reader|
      steps = YAML.load_file(File.join(ROOT, reader)).dig("runs", "steps")
      assert steps.any? { |step| step.dig("with", "run-id") && step.dig("with", "name").to_s.start_with?(name) },
        "#{reader} no longer takes #{name} from another run: move it to three days"
    end
    reused = uploads.select { |name, _| REUSED.keys.any? { |prefix| name.start_with?(prefix) } }

    assert_equal %w[runtime-${{], reused.map(&:first).map { |name| name.sub(/\$\{\{.*\z/, "${{") }.uniq.sort
    reused.each { |name, days| assert_equal 90, days, "#{name}, which a later run takes, is kept #{days.inspect} days" }
  end

  def test_what_only_the_run_reads_is_kept_three_days
    own = uploads.reject { |name, _| read_later?(name) }

    refute_empty own
    own.each { |name, days| assert_equal 3, days, "#{name}, which only its own run reads, is kept #{days.inspect} days" }
  end

  def test_no_other_workflow_or_script_reads_what_the_run_keeps_three_days
    readers = Dir.glob(".github/{workflows,scripts}/*", base: ROOT).reject { |path| path.end_with?("/ci.yml") }
    texts = readers.to_h { |path| [path, File.read(File.join(ROOT, path))] }
    uploads.reject { |name, _| read_later?(name) }.map(&:first).uniq.each do |name|
      stem = name.sub(/\$\{\{.*\z/, "")
      asked = /\b(?:name|pattern):?\s+["']?#{Regexp.escape(stem)}/
      texts.each { |path, text| refute asked.match?(text), "#{path} reads #{name}, which ci.yml keeps three days" }
    end
  end

  private def read_later?(name) = name == PASSED || [*REUSED.keys, *READ_LATER.keys, *LOGS].any? { |prefix| name.start_with?(prefix) }

  # Each upload in ci.yml and the actions it runs, by artifact name, with
  # its retention-days.
  private def uploads
    workflow = YAML.load_file(File.join(ROOT, ".github", "workflows", "ci.yml"), aliases: true)
    actions = Dir[File.join(ROOT, ".github", "actions", "*", "action.yml")].map { |path| YAML.load_file(path).dig("runs", "steps") }
    (workflow.fetch("jobs").values.flat_map { |job| job.fetch("steps", []) } + actions.flatten)
      .select { |step| step["uses"].to_s.start_with?("actions/upload-artifact@") }
      .map { |step| [step.dig("with", "name"), step.dig("with", "retention-days")] }
  end
end
