# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/check_steps"
require "stringio"

# Which steps the fast check before a push runs for the files the commits
# change (tasks/check_steps.rb), and how each is started, with a stand-in
# for what git says changed.
class CheckStepsTest < Minitest::Test
  # What FastCheck answers, for +changed+ files, of which +deleted+ are
  # gone: that they are among a lint's files, and what they touch.
  Change = Struct.new(:changed, :deleted, :signed, :documented, :restyled, :relicensed) do
    def among(targets) = changed & targets
    def present = changed - deleted
    def removed? = !deleted.empty?
    def library? = changed.any? { |path| path.match?(%r{\Alib/.*\.rb\z}) }
    alias_method :signed?, :signed
    alias_method :documented?, :documented
    alias_method :restyled?, :restyled
    alias_method :relicensed?, :relicensed
  end

  # The files each lint reads, and where shellcheck is, if it is.
  Files = Struct.new(:shellcheck) do
    def shell(_root) = %w[bin/a.sh]
    def workflows(_root) = %w[.github/workflows/ci.yml]
    def c(_root) = %w[launcher.c]
    def usage_specs(_root) = %w[fledge.usage.kdl]
    def which(_name) = shellcheck
    def library(_root) = Array.new(400) { |index| "lib/#{'a' * 30}#{index}.rb" } + %w[lib/a.rb lib/b.rb]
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

  def steps(changed: [], deleted: [], signed: false, documented: false, restyled: false, relicensed: false, shellcheck: "/bin/shellcheck",
    tests: [], environment: {}
  )
    change = Change.new(changed, deleted, signed, documented, restyled, relicensed)
    CheckSteps.new(check: change, root: ROOT, tests:, lint_files: Files.new(shellcheck), environment:)
  end

  def commands(jobs) = jobs.to_h { |job| [job.name, job.command] }

  def test_each_unit_test_file_is_a_step_that_runs_it_as_rake_test_does_and_prints_only_a_failure
    step = steps(tests: %w[test/a_test.rb]).tests.first

    assert_equal ["test/a_test.rb", ParallelRuns.test_command(%w[test/a_test.rb], %w[--verbose]), true], [step.name, step.command, step.quiet]
  end

  # Whether the step of a unit test file that defines +tests+ passes.
  def passes?(tests)
    File.write("a_test.rb", "class ATest < Minitest::Test\n  #{tests}\nend\n")
    ParallelRuns.new(processes: 1, out: StringIO.new, grouped: false).run(steps(tests: %w[a_test.rb]).tests).first.passed
  end

  def test_a_unit_test_file_that_passes_passes_its_step
    assert passes?("def test_a = assert(true)")
  end

  # CI runs the unit tier with --verbose, which prints each test's time: a
  # helper named time replaces it and ends the run.
  def test_a_unit_test_file_that_ends_a_verbose_run_fails_its_step
    refute passes?("def time = Object.new\n  def test_a = assert(true)")
  end

  # CI runs the files of the tier in few processes, so one that exits ends
  # the run before the others' tests, with a status that says it passed.
  def test_a_unit_test_that_exits_fails_its_step
    refute passes?("def test_a = exit")
    refute passes?("def test_a = exit!(0)")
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

  def test_a_change_to_nothing_runs_only_the_check_that_reads_the_whole_repository
    assert_equal ["rake lint:alibi"], steps.lints.map(&:name)
  end

  def long = Array.new(300) { |index| "lib/#{'a' * 30}#{index}.rb" }

  # RuboCop picks the Ruby out of the files it is given, so that the check
  # doesn't spend time listing every file it inspects.
  def test_rubocop_is_given_the_changed_files_and_reads_those_it_knows_as_ruby
    jobs = commands(steps(changed: %w[lib/a.rb README.md gone.rb], deleted: %w[gone.rb]).lints)

    assert_equal %w[bundle exec rubocop --force-exclusion --only-recognized-file-types lib/a.rb README.md], jobs.fetch("RuboCop on the changed files")
  end

  def test_a_change_to_rubocops_configuration_has_it_read_every_file_git_tracks
    assert_equal %w[bundle exec rake rubocop], commands(steps(restyled: true).lints).fetch("RuboCop on every file")
  end

  # A command line is limited to 32,767 characters on Windows.
  def test_a_list_of_files_too_long_for_a_command_line_has_each_tool_read_every_file
    jobs = commands(steps(changed: long).lints)

    assert_equal %w[bundle exec rake rubocop], jobs.fetch("RuboCop on every file")
    assert_equal %w[reuse lint], jobs.fetch("reuse lint")
    assert_equal %w[bundle exec steep check], jobs.fetch("steep check")
  end

  def test_reuse_reads_only_the_files_a_change_leaves
    jobs = commands(steps(changed: %w[README.md lib/a.rb]).lints)

    assert_equal %w[reuse lint-file README.md lib/a.rb], jobs.fetch("reuse lint-file on the changed files")
  end

  # A license's last user may be gone, and REUSE.toml and LICENSES/ say
  # what every file may hold.
  def test_a_deleted_file_or_a_change_to_the_licensing_has_reuse_read_every_file
    [steps(changed: %w[gone.rb], deleted: %w[gone.rb]), steps(changed: %w[REUSE.toml], relicensed: true)].each do |steps|
      assert_equal %w[reuse lint], commands(steps.lints).fetch("reuse lint")
    end
  end

  # A file of lib/ can break its own types alone, since Steep reads every
  # other file's from sig/; signatures and implementations are compared
  # over all of lib/.
  def test_a_change_to_lib_alone_type_checks_the_files_it_changes_and_compares_the_signatures
    jobs = commands(steps(changed: %w[lib/a.rb lib/fledge/data.yml gone.rb]).lints)

    assert_equal %w[bundle exec steep check lib/a.rb], jobs.fetch("steep check on the changed files")
    assert_equal %w[bundle exec rake rbs:parity], jobs.fetch("rake rbs:parity")
    refute jobs.key?("rake lint:rbs")
  end

  # A file of lib/ that is gone leaves nothing to type check, but its
  # signatures without an implementation.
  def test_a_deleted_file_of_lib_compares_the_signatures_alone
    jobs = commands(steps(changed: %w[lib/gone.rb], deleted: %w[lib/gone.rb]).lints)

    assert_equal %w[bundle exec rake rbs:parity], jobs.fetch("rake rbs:parity")
    assert_empty jobs.keys.grep(/steep/)
  end

  def test_a_change_to_a_file_of_lib_that_is_no_ruby_runs_neither
    assert_empty commands(steps(changed: %w[lib/fledge/data.yml]).lints).keys.grep(/steep|rbs/)
  end

  def test_a_changed_signature_type_checks_everything_and_runs_every_rbs_check
    jobs = commands(steps(changed: %w[sig/a.rbs lib/a.rb], signed: true, documented: true).lints)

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
    jobs = commands(steps(changed: %w[REUSE.toml], relicensed: true, environment: env).lints)

    assert_equal [env, "reuse", "lint"], jobs.fetch("reuse lint")
    assert_equal [env, "bundle", "exec", "rake", "lint:alibi"], jobs.fetch("rake lint:alibi")
  end
end
