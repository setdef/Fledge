# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/check_steps"

# Which steps the fast check before a push runs for the files the commits
# change (tasks/check_steps.rb), and how each is started, with a stand-in
# for what git says changed.
class CheckStepsTest < Minitest::Test
  # What FastCheck answers, for +changed+ files: that they are among a
  # lint's files, and whether they touch what Steep, RDoc, or RuboCop's
  # configuration read.
  Change = Struct.new(:changed, :typed, :documented, :restyled) do
    def among(targets) = changed & targets
    alias_method :typed?, :typed
    alias_method :documented?, :documented
    alias_method :restyled?, :restyled
  end

  # The files each lint reads, and where shellcheck is, if it is.
  Files = Struct.new(:shellcheck) do
    def shell(_root) = %w[bin/a.sh]
    def workflows(_root) = %w[.github/workflows/ci.yml]
    def c(_root) = %w[launcher.c]
    def usage_specs(_root) = %w[fledge.usage.kdl]
    def which(_name) = shellcheck
    def rubocop_inspects = %w[lib/a.rb lib/b.rb]
  end

  # A ParallelRuns that records the lanes it is given, each call after the
  # one before has returned, and answers each job as its result.
  class Recorder
    attr_reader :calls

    def initialize = @calls = []

    def run_lanes(lanes)
      @calls << lanes.map { |lane| lane.map(&:name) }
      lanes.flatten(1)
    end
  end

  ROOT = File.expand_path("..", __dir__)

  def steps(changed: [], typed: false, documented: false, restyled: false, shellcheck: "/bin/shellcheck", rubocop_inspects: nil, unit: nil)
    change = Change.new(changed, typed, documented, restyled)
    CheckSteps.new(check: change, root: ROOT, lint_files: Files.new(shellcheck), rubocop_inspects:, unit:)
  end

  def commands(jobs) = jobs.to_h { |job| [job.name, job.command] }

  def test_the_unit_tests_are_a_lane_of_one_step_that_rake_runs
    assert_equal({ "rake test" => %w[bundle exec rake test] }, commands(steps.tests))
  end

  # Where the check keeps the unit tests' passes (UnitCheck), their lane
  # runs the files whose pass no longer holds, and is empty when every
  # pass holds.
  def test_the_unit_tests_whose_passes_the_check_keeps_are_the_steps_of_their_lane
    step = ParallelRuns::Job.new(name: "the unit tests of 1 file(s)", command: %w[ruby file_forks.rb test/a_test.rb])

    assert_equal [step], steps(unit: Struct.new(:jobs).new([step])).tests
    assert_empty steps(unit: Struct.new(:jobs).new([])).tests
  end

  # The unit tests and the lints are two lanes that run at once.
  def test_the_two_lanes_run_at_once
    runs = Recorder.new
    plan = steps

    results = plan.run(runs)

    assert_equal [[["rake test"], plan.lints.map(&:name)]], runs.calls
    assert_equal plan.tests + plan.lints, results
  end

  def test_a_lane_with_no_step_is_left_out
    runs = Recorder.new
    plan = steps(unit: Struct.new(:jobs).new([]))

    plan.run(runs)

    assert_equal [[plan.lints.map(&:name)]], runs.calls
  end

  def test_a_change_to_nothing_runs_only_the_checks_that_read_the_whole_repository
    assert_equal ["reuse lint", "rake lint:alibi", "rake package:check"], steps.lints.map(&:name)
  end

  def test_rubocop_reads_only_the_ruby_files_a_change_touches
    jobs = commands(steps(changed: %w[lib/a.rb README.md]).lints)

    assert_equal %w[bundle exec rubocop --force-exclusion lib/a.rb], jobs.fetch("RuboCop on 1 changed file(s)")
  end

  def test_a_change_to_rubocops_configuration_has_it_read_every_file_git_tracks
    jobs = commands(steps(restyled: true).lints)

    assert_equal %w[bundle exec rake rubocop], jobs.fetch("RuboCop on 2 changed file(s)")
  end

  # A command line is limited to 32,767 characters on Windows.
  def test_a_list_of_files_too_long_for_a_command_line_has_rake_read_every_file
    long = Array.new(300) { |index| "lib/#{'a' * 30}#{index}.rb" }
    steps = steps(changed: long, rubocop_inspects: long)

    assert_equal %w[bundle exec rake rubocop], commands(steps.lints).fetch("RuboCop on 300 changed file(s)")
  end

  def test_typed_code_adds_steep_and_the_rbs_checks_and_documented_code_adds_rdocs_coverage
    jobs = commands(steps(typed: true, documented: true).lints)

    assert_equal %w[bundle exec steep check], jobs.fetch("steep check")
    assert_equal %w[bundle exec rake lint:rbs], jobs.fetch("rake lint:rbs")
    assert_equal %w[bundle exec rake rdoc:coverage], jobs.fetch("rake rdoc:coverage")
    assert_equal "rake package:check", steps(typed: true).lints.last.name
  end

  def test_a_changed_shell_script_and_workflow_are_checked_with_the_shellcheck_that_which_finds
    jobs = commands(steps(changed: %w[bin/a.sh .github/workflows/ci.yml]).lints)

    assert_equal %w[/bin/shellcheck bin/a.sh], jobs.fetch("shellcheck on bin/a.sh")
    assert_equal %w[actionlint -shellcheck=/bin/shellcheck .github/workflows/ci.yml], jobs.fetch("actionlint on .github/workflows/ci.yml")
    assert_empty steps.problems
  end

  def test_a_changed_shell_script_with_no_shellcheck_is_a_problem_and_no_step
    steps = steps(changed: %w[bin/a.sh], shellcheck: nil)

    assert_empty steps.lints.map(&:name).grep(/shellcheck/)
    assert_equal ["bin/a.sh: no shellcheck on PATH to check with; mise install puts it there"], steps.problems
  end

  def test_a_changed_c_file_is_checked_with_clang_format
    assert_equal %w[clang-format --dry-run --Werror launcher.c], commands(steps(changed: %w[launcher.c]).lints).fetch("clang-format on launcher.c")
  end

  def test_a_changed_usage_spec_runs_usage_lint
    assert_equal %w[bundle exec rake usage:lint], commands(steps(changed: %w[fledge.usage.kdl]).lints).fetch("rake usage:lint")
  end
end
