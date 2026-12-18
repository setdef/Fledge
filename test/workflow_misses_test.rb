# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# misses.yml, the daily check of what every file of lib/'s tests miss
# (tasks/misses.rb), and the step of ci.yml's x86_64 Linux leg that checks
# each push's.
class WorkflowMissesTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def daily = YAML.safe_load_file(File.join(ROOT, ".github/workflows/misses.yml"))

  def ci = YAML.safe_load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true)

  def setup_steps = YAML.safe_load_file(File.join(ROOT, ".github/actions/misses-setup/action.yml")).dig("runs", "steps")

  def leg_steps = ci.dig("jobs", "check", "steps")

  # Every setdef repository shares the Free plan's 20 concurrent jobs,
  # so the daily run holds two runners at most, and one run at a time.
  def test_the_daily_run_holds_two_runners_at_most
    verify = daily.dig("jobs", "verify")

    assert_equal 2, verify.dig("strategy", "max-parallel")
    assert_equal "groups", verify.fetch("needs")
    assert_equal({ "group" => "${{ github.workflow }}", "cancel-in-progress" => false }, daily.fetch("concurrency"))
  end

  # The push's check runs in the leg that installs pym, never in a job of
  # its own (issue 307, requirement 1), with the gate, which the plan
  # gives that leg on every push but a version commit's.
  def test_each_push_is_checked_in_the_x86_64_linux_leg
    step = ci.dig("jobs", "check", "steps").find { |each| each["run"].to_s.include?("tasks/misses.rb check") }

    assert_equal "steps.plan.outputs.gate == 'true'", step.fetch("if")
    assert_equal "${{ needs.plan.outputs.base }}", step.dig("env", "BASE")
  end

  # The unit tests skip a test whose tool is missing, and pym leaves a
  # skipped test out of the controls (project-tools.md, "A test that skips
  # isn't a control"), so a run with fewer tools than the leg that wrote
  # the record measures other misses.
  def test_the_daily_run_has_the_ruby_and_the_tools_of_the_leg
    pin = setup_steps.find { |each| each["run"].to_s.include?("ruby-pin.sh") }
    ruby = setup_steps.find { |each| each["uses"].to_s.start_with?("ruby/setup-ruby@") }
    install = setup_steps.find { |each| each["run"].to_s.include?(".github/scripts/mise-install.sh") }
    leg_ruby = leg_steps.find { |each| each["uses"].to_s.start_with?("ruby/setup-ruby@") }

    assert_equal leg_ruby.fetch("uses"), ruby.fetch("uses")
    assert_equal "${{ steps.#{pin.fetch('id')}.outputs.ruby }}", ruby.dig("with", "ruby-version")
    assert_equal ".github/scripts/mise-install.sh", install.fetch("run"), "no tool named, so mise installs every tool of this system, as the leg does"
    assert_equal ci.dig("jobs", "check", "env", "MISE_DISABLE_TOOLS"), install.dig("env", "MISE_DISABLE_TOOLS")
  end
end
