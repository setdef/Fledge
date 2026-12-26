# frozen_string_literal: true

require_relative "../test_helper"
require "open3"

# .github/scripts/named-check.sh, by which a run's page says which check of a
# step that runs several failed. Each test runs it with sh.
class NamedCheckScriptTest < Minitest::Test
  SCRIPT = File.expand_path("../../.github/scripts/named-check.sh", __dir__)

  def setup
    skip "the workflow's steps that run it are Linux's" if Gem.win_platform?
  end

  def test_a_check_that_passes_prints_what_its_command_does_and_no_annotation
    assert_equal ["out\nerr\n", 0], run_check("echo out; echo err >&2")
  end

  def test_a_check_that_fails_is_named_with_its_status_and_keeps_it
    assert_equal ["::error title=ruby/spec in Alpine failed::sh ended with status 7; the step's log has what it printed.\n", 7], run_check("exit 7")
  end

  # What rake prints last is how to trace it, so the line that names the task
  # is looked for.
  def test_a_failed_rake_says_which_of_its_tasks_failed
    { "Tasks: TOP => default => lint:shell" => "echo '(See full trace)'", "❌ RuboCop found 100% offenses" => ":" }.each do |line, after|
      output, status = run_check("echo '#{line}'; #{after}; exit 1")

      assert_equal "::error title=ruby/spec in Alpine failed::#{line.sub('%', '%25')}", output.lines(chomp: true).last
      assert_equal 1, status
    end
  end

  private def run_check(script)
    output, status = Open3.capture2e("sh", SCRIPT, "ruby/spec in Alpine", "sh", "-c", script)
    [output.force_encoding(Encoding::UTF_8), status.exitstatus]
  end
end
