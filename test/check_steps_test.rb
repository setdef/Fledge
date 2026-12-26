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

  # A ParallelRuns that records what it is given to run, and within how
  # many seconds.
  class Recorder
    attr_reader :calls

    def initialize = @calls = []

    def run_within(seconds, jobs)
      @calls << [seconds, jobs.map(&:name)]
      [jobs, []]
    end
  end

  ROOT = File.expand_path("..", __dir__)

  def steps(changed: [], typed: false, documented: false, restyled: false, shellcheck: "/bin/shellcheck", rubocop_inspects: nil, tests: [], environment: {})
    change = Change.new(changed, typed, documented, restyled)
    CheckSteps.new(check: change, root: ROOT, tests:, lint_files: Files.new(shellcheck), rubocop_inspects:, environment:)
  end

  def commands(jobs) = jobs.to_h { |job| [job.name, job.command] }

  def test_each_unit_test_file_is_a_step_that_runs_it_as_rake_test_does_and_prints_only_a_failure
    step = steps(tests: %w[test/a_test.rb]).tests.first

    assert_equal ["test/a_test.rb", ParallelRuns.test_command(%w[test/a_test.rb]), true], [step.name, step.command, step.quiet]
  end

  # The lints start first, within one limit with the tests.
  def test_the_lints_and_the_tests_share_the_limit_and_the_lints_start_first
    runs = Recorder.new
    plan = steps(tests: %w[test/a_test.rb test/b_test.rb])

    results, unfinished = plan.run(runs, 40)

    assert_equal [[40, [*plan.lints.map(&:name), "test/a_test.rb", "test/b_test.rb"]]], runs.calls
    assert_equal plan.lints + plan.tests, results
    assert_empty unfinished
  end

  def test_a_change_to_nothing_runs_only_the_checks_that_read_the_whole_repository
    assert_equal ["reuse lint", "rake lint:alibi"], steps.lints.map(&:name)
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

  # REUSE and Alibi read every file git does not ignore, so they are told
  # through the environment to ignore what the check leaves out.
  def test_the_lints_that_read_every_file_start_in_the_environment_given
    env = { "GIT_CONFIG_COUNT" => "1" }
    jobs = commands(steps(environment: env).lints)

    assert_equal [env, "reuse", "lint"], jobs.fetch("reuse lint")
    assert_equal [env, "bundle", "exec", "rake", "lint:alibi"], jobs.fetch("rake lint:alibi")
  end
end
