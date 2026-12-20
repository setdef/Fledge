# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/check_steps"

# Which steps the fast check before a push runs for the files the commits
# change (tasks/check_steps.rb), and how each is started, with a stand-in
# for what git says changed.
class CheckStepsTest < Minitest::Test
  # What FastCheck answers, for +changed+ files: that they are among a
  # lint's files, whether they touch what Steep, RDoc, or RuboCop's
  # configuration read, and which integration tests to run.
  Change = Struct.new(:changed, :typed, :documented, :restyled, :integration_tests) do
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

  def steps(changed: [], typed: false, documented: false, restyled: false, integration_tests: [], shellcheck: "/bin/shellcheck", rubocop_inspects: nil, runtimes: nil,
    passes: nil, used_code: nil, unit: nil
  )
    change = Change.new(changed, typed, documented, restyled, integration_tests)
    CheckSteps.new(check: change, root: ROOT, lint_files: Files.new(shellcheck), rubocop_inspects:, runtimes:, passes:, used_code:, unit:)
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

  def test_a_change_to_no_integration_test_leaves_their_lane_empty
    assert_empty steps.integration
  end

  # The integration tests run in a lane of their own, through rake, as
  # the gate runs the tier, with each file's skips listed at the end.
  def test_the_integration_tests_are_a_lane_of_one_step_that_rake_runs_with_the_files_named
    files = %w[test/integration/a_test.rb test/integration/b_test.rb]
    env = { "TEST" => files.join(","), "FLEDGE_SKIP_SUMMARY" => "1" }

    assert_equal({ "rake test:integration on 2 file(s)" => [env, "bundle", "exec", "rake", "test:integration"] },
      commands(steps(integration_tests: files).integration))
  end

  # A file whose pass still holds (TestPasses#runs?) is left out,
  # and every Ruby of the step writes the code it uses into the folder.
  def test_the_lane_leaves_out_the_files_whose_pass_holds_and_records_the_code_the_rest_use
    files = %w[test/integration/a_test.rb test/integration/b_test.rb test/integration/mobile_extensions_project_test.rb]
    passes = Struct.new(:reused) { def runs?(file) = !reused.include?(file) }.new([files[0], files[2]])
    plan = steps(integration_tests: files, passes:, used_code: "/tmp/used")
    env, = plan.integration.first.command

    assert_equal [["rake test:integration on test/integration/b_test.rb"], []], [plan.integration.map(&:name), plan.apart]
    assert_equal ["/tmp/used", ROOT, RbConfig.ruby], env.values_at("FLEDGE_USED_CODE", "FLEDGE_USED_CODE_ROOT", "FLEDGE_USED_CODE_RUBY")
    assert_match %r{\A-r\S+/tasks/used_code\.rb(?: |\z)}, env.fetch("RUBYOPT")
  end

  # shipped_libraries_test.rb failed beside other processes on a Mac, so
  # CI runs the files of ParallelRuns::ALONE one at a time after the rest,
  # and so does the check.
  def test_the_integration_tests_that_need_the_desktop_to_themselves_are_not_in_the_lane
    files = ["test/integration/a_test.rb", *ParallelRuns::ALONE]
    lane = commands(steps(integration_tests: files).integration)

    assert_equal ["test/integration/a_test.rb"], lane.values.first.first.fetch("TEST").split(",")
  end

  # mobile_extensions_project_test.rb takes about as long as the rest of
  # the tier, so it runs in a lane of its own and the check takes as long
  # as the longer of the two.
  def test_an_integration_test_that_runs_apart_has_a_lane_of_its_own_and_leaves_the_integration_lane
    files = ["test/integration/a_test.rb", *ParallelRuns::APART]
    plan = steps(integration_tests: files)

    assert_equal ["test/integration/a_test.rb"], plan.integration.first.command.first.fetch("TEST").split(",")
    assert_equal ParallelRuns::APART.map { |file| ["rake test:integration on #{file}"] }, plan.apart.map { |lane| lane.map(&:name) }
  end

  def test_the_integration_tests_that_need_the_desktop_to_themselves_run_one_step_each_after_the_lanes
    jobs = steps(integration_tests: ["test/integration/a_test.rb", *ParallelRuns::ALONE]).alone

    assert_equal ParallelRuns::ALONE.map { |file| ["rake test:integration on #{file}", { "TEST" => file, "FLEDGE_SKIP_SUMMARY" => "1" }] },
      jobs.map { |job| [job.name, job.command.first] }
  end

  # A runtime left in tmp/runtime by another commit's build must not be
  # tested as this commit's (CheckoutRuntimes), so every integration step
  # takes the folder of the runtimes the check allows.
  def test_every_integration_step_takes_its_runtimes_from_the_folder_named
    plan = steps(integration_tests: ["test/integration/a_test.rb", *ParallelRuns::APART, *ParallelRuns::ALONE], runtimes: "/checked")
    jobs = plan.integration + plan.apart.flatten(1) + plan.alone

    assert_equal ["/checked"], jobs.map { |job| job.command.first.fetch("FLEDGE_RUNTIME_DIR") }.uniq
  end

  def test_a_lane_of_only_the_tests_that_need_the_desktop_is_empty
    plan = steps(integration_tests: ParallelRuns::ALONE)

    assert_empty plan.integration
    assert_equal 2, plan.alone.size
  end

  # Desktop work that shares the computer with the unit tests and the
  # lints is what failed on a Mac.
  def test_the_lanes_run_at_once_and_then_the_tests_that_need_the_desktop_one_after_another
    runs = Recorder.new
    plan = steps(integration_tests: ["test/integration/a_test.rb", *ParallelRuns::APART, *ParallelRuns::ALONE])

    results = plan.run(runs)

    apart = ParallelRuns::APART.map { |file| ["rake test:integration on #{file}"] }
    lanes = [["rake test"], plan.lints.map(&:name), ["rake test:integration on test/integration/a_test.rb"], *apart]
    alone = [ParallelRuns::ALONE.map { |file| "rake test:integration on #{file}" }]

    assert_equal [lanes, alone], runs.calls
    assert_equal plan.tests + plan.lints + plan.integration + plan.apart.flatten(1) + plan.alone, results
  end

  def test_a_change_to_no_integration_test_has_no_lane_for_them_and_no_pass_for_the_desktop
    runs = Recorder.new
    plan = steps

    plan.run(runs)

    assert_equal [[["rake test"], plan.lints.map(&:name)]], runs.calls
  end

  def test_a_change_to_no_integration_test_runs_none_alone
    assert_empty steps.alone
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
