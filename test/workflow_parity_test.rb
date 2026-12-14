# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "tmpdir"
require "yaml"

# How ci.yml's legs run the parity check (tasks/parity.rb): on apps built
# on each platform's default runtime, and where CI builds an opt-in runtime
# for the platform (ADR 111), on apps built on that too.
class WorkflowParityTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  CI = YAML.load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true)

  def steps = CI.dig("jobs", "check", "steps")
  def legs = CI.dig("jobs", "check", "strategy", "matrix", "include")
  def parity_steps = steps.select { |step| step["run"].to_s.match?(/\brake\b.*\bparity\b/) }
  def default_step = parity_steps.find { |step| step["name"].start_with?("Check parity with ruby main.rb and bundle exec (") }
  def copyleft_step = parity_steps.find { |step| step["name"].include?("on the opt-in runtime") }

  def test_each_runtime_has_a_step_that_runs_the_check_and_no_other_step_does
    assert_equal [default_step, copyleft_step].map { |step| step.fetch("name") }.sort, parity_steps.map { |step| step.fetch("name") }.sort
  end

  def test_the_default_runtimes_run_is_the_check_with_no_arguments
    assert_equal "bundle exec rake parity", default_step.fetch("run")
  end

  def test_the_opt_in_runtimes_run_names_the_platform_and_asks_for_the_opt_in_runtime
    assert_equal 'bundle exec rake "parity[$PLATFORM,optin]"', copyleft_step.fetch("run")
    assert_equal "${{ matrix.platform }}", CI.dig("jobs", "check", "env", "PLATFORM")
  end

  # The step's script as YAML parsed it, with a bundle that logs how it
  # was asked, for a leg of +platform+.
  def test_the_opt_in_runtimes_run_hands_the_platform_to_rake
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "bundle"), "#!/bin/sh\necho \"$@\"\n")
      File.chmod(0o755, File.join(dir, "bundle"))
      env = { "PATH" => "#{dir}:#{ENV.fetch('PATH')}", "PLATFORM" => "aarch64-linux" }
      out, result = Open3.capture2e(env, "bash", "-e", "-o", "pipefail", "-c", copyleft_step.fetch("run"))

      assert_predicate result, :success?, out
      assert_equal "exec rake parity[aarch64-linux,optin]\n", out
    end
  end

  # The build step builds an opt-in runtime for every desktop leg, and the
  # check on it runs on each of them, when the comparison of the two
  # runtimes finds a file that differs.
  def test_the_opt_in_runtimes_run_is_on_every_leg_that_builds_a_opt_in_runtime_and_waits_on_the_comparison
    script = steps.find { |step| step["name"].to_s.start_with?("Build the ${{ matrix.platform }} runtime") }.fetch("run")
    patterns = script.scan(/^\s*(\S+(?: \| \S+)*)\)\n((?:(?!\s*;;|\s*\S+\)\n).*\n)*)/).flat_map { |pattern, body| body.include?("optin") ? pattern.split(" | ") : [] }
    built = legs.select { |leg| patterns.any? { |pattern| File.fnmatch(pattern, leg.fetch("platform")) } }

    assert_equal legs, built
    assert_operator copyleft_step.fetch("if"), :start_with?, "steps.compare.outputs.differs == 'true' && ("
    assert_equal "ruby tasks/runtime_comparison.rb tmp/runtime \"$PLATFORM\"", compare_step.fetch("run")
  end

  def compare_step = steps.find { |step| step["id"] == "compare" }

  # A pair of runtimes that differ is checked, never a reason to stop the
  # run: a release of Outfit whose rubies differ must be tested with nobody
  # in the path.
  def test_no_step_stops_the_run_because_two_runtimes_differ
    stopping = steps.select { |step| step["if"].to_s.match?(/steps\.compare[-\w]*\.outputs\.differs/) && step["run"].to_s.match?(/\bexit\s+[1-9]|::error::/) }

    assert_empty stopping.map { |step| step["name"] }
  end

  def test_the_comparison_comes_after_the_runtime_is_given_to_the_run_and_before_the_check_on_the_opt_in_runtime
    names = steps.map { |step| step["name"].to_s }

    assert_operator names.index { |name| name.start_with?("Give the run the ${{ matrix.platform }} runtime") }, :<, names.index(compare_step.fetch("name"))
    assert_operator names.index(compare_step.fetch("name")), :<, names.index(copyleft_step.fetch("name"))
  end

  # Whenever the default runtime's run happens on one of those legs, so
  # does the opt-in runtime's, with the same runtimes to run on.
  def test_the_opt_in_runtimes_run_happens_whenever_the_default_runtimes_does
    outputs = default_step.fetch("if").scan(/steps\.plan\.outputs\[format\('[a-z]+-\{0\}', matrix\.platform\)\] == 'true'/)

    assert_equal 2, outputs.size
    outputs.each { |output| assert_includes copyleft_step.fetch("if"), output }
    assert_includes compare_step.fetch("if"), outputs.first
    assert_equal default_step.fetch("env"), copyleft_step.fetch("env")
    assert_equal default_step.fetch("timeout-minutes"), copyleft_step.fetch("timeout-minutes")
  end

  def test_the_opt_in_runtimes_run_comes_after_the_runtime_is_given_to_the_run
    names = steps.map { |step| step["name"].to_s }

    assert_operator names.index { |name| name.start_with?("Give the run the ${{ matrix.platform }} runtime") }, :<, names.index(copyleft_step.fetch("name"))
  end
end
