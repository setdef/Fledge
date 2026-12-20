# frozen_string_literal: true

require_relative "integration_check"
require_relative "lint_files"
require_relative "parallel_runs"

# The steps of the fast check before a push (bin/check, tasks/check.rake),
# as commands that tasks/parallel_runs.rb runs in lanes at once: the
# unit tests in one, those whose pass no longer holds where the check
# keeps their passes (tasks/unit_check.rb); every
# lint, the type checks, and the package check, one after another, in
# the second; and the integration tests, when the commits change a file
# that any reads, in the third, and each one that runs apart in a lane
# of its own. The integration tests that need the
# desktop to themselves run one at a time once the lanes have ended. A
# step is a command of its own, and not a rake task run in this process,
# so that its output is whole and apart from the other lanes', and so
# that stopping the check can end it.
#
# Which steps the check has depends on the files the commits change
# (tasks/fast_check.rb), and a step that needs a tool this computer lacks
# is a problem, named in the check's failures, instead of a step.
class CheckSteps
  # The longest list of files, in characters, that a RuboCop command may
  # name. Windows allows a command line 32,767 characters, so a longer list
  # leaves it to RuboCop's rake task, which inspects every file git tracks.
  RUBOCOP_ARGUMENTS = 8000

  # What the steps answer to: +check+ (a FastCheck) says what changed, and
  # +lint_files+ (LintFiles) which files in +root+, the repository, each
  # lint reads, the files RuboCop inspects (+rubocop_inspects+) among
  # them, and where an executable is on the PATH, if it is. The
  # integration tests take their runtimes from the folder +runtimes+,
  # when it is named (CheckoutRuntimes), and leave out each file that
  # +passes+ (TestPasses), when given, says needn't run, writing
  # the code they use into the folder +used_code+, when it is named. The
  # unit tests are +unit+'s steps (UnitCheck), where the check keeps their
  # passes, and rake test's otherwise.
  def initialize(check:, root:, lint_files: LintFiles, rubocop_inspects: nil, runtimes: nil, passes: nil, used_code: nil, unit: nil)
    @check = check
    @root = root
    @runtimes = runtimes
    @passes = passes
    @used_code = used_code
    @unit = unit
    @lint_files = lint_files
    @rubocop_inspects = rubocop_inspects

    @problems = []
  end

  # Runs the steps with +runs+ (a ParallelRuns): the lanes at once, then
  # the steps that need the desktop to themselves one after another, when
  # there are any. Answers each step's result, in that order.
  def run(runs)
    lanes = [tests, lints, integration, *apart].reject(&:empty?)
    results = runs.run_lanes(lanes)
    results += runs.run_lanes([alone]) unless alone.empty?
    results
  end

  # The unit tests, the first lane: those whose pass no longer holds
  # (UnitCheck#jobs), or every one through rake test.
  def tests
    @unit ? @unit.jobs : [job("rake test", *rake("test"))]
  end

  # The integration test files the check runs: those FastCheck chooses
  # (FastCheck#integration_tests) whose record of a pass, if any, no
  # longer holds (TestPasses#runs?).
  def integration_tests
    @integration_tests ||= @check.integration_tests.select { |file| @passes.nil? || @passes.runs?(file) }
  end

  # The integration tests the check runs, but for those that need the
  # desktop to themselves, and those that run apart, or none.
  def integration
    files = integration_tests - ParallelRuns::ALONE - ParallelRuns::APART
    files.empty? ? [] : [integration_job(files)]
  end

  # The lanes of the integration tests that run in a process of their own
  # (ParallelRuns::APART), a lane for each, beside the integration lane.
  def apart
    (integration_tests & ParallelRuns::APART).map { |file| [integration_job([file])] }
  end

  # The integration tests that need the desktop to themselves, a step
  # for each, which run one at a time once every lane has ended, as CI
  # runs them (ParallelRuns::ALONE).
  def alone
    (integration_tests & ParallelRuns::ALONE).map { |file| integration_job([file]) }
  end

  # Every other step, in the order they run.
  def lints
    @lints ||= [*rubocop, *shellcheck, *clang_format, *usage, reuse, alibi, *typed, *documented, package]
  end

  # What stops the check from running a step it would run, as sentences
  # that name each one.
  def problems
    lints
    @problems
  end

  private def rake(*tasks) = ["bundle", "exec", "rake", *tasks]

  private def integration_job(files) = IntegrationCheck.new(files:, runtimes: @runtimes, used_code: @used_code).job

  private def job(name, *command) = ParallelRuns::Job.new(name:, command:)

  private def rubocop
    inspected = @rubocop_inspects || @lint_files.rubocop_inspects
    files = @check.restyled? ? inspected : @check.among(inspected)
    return [] if files.empty?

    narrowed = ["bundle", "exec", "rubocop", "--force-exclusion", *files]
    command = (@check.restyled? || narrowed.join(" ").size > RUBOCOP_ARGUMENTS) ? rake("rubocop") : narrowed
    [job("RuboCop on #{files.size} changed file(s)", *command)]
  end

  # actionlint passes without a word when it finds no shellcheck, so a
  # missing shellcheck fails here, as it does in lint:workflows.
  private def shellcheck
    path = @lint_files.which("shellcheck")
    {
      @lint_files.shell(@root) => (path && [path]),
      @lint_files.workflows(@root) => (path && ["actionlint", "-shellcheck=#{path}"]),
    }.filter_map { |files, command| linter(files, command) }
  end

  private def clang_format = [linter(@lint_files.c(@root), %w[clang-format --dry-run --Werror])].compact

  private def linter(files, command)
    changed = @check.among(files)
    return if changed.empty?

    unless command
      @problems << "#{changed.join(' ')}: no shellcheck on PATH to check with; mise install puts it there"
      return
    end
    job("#{File.basename(command.first)} on #{changed.join(' ')}", *command, *changed)
  end

  # usage lint reads one spec a time, so a change to the spec runs the
  # gate's task, which lints each.
  private def usage = @check.among(@lint_files.usage_specs(@root)).empty? ? [] : [job("rake usage:lint", *rake("usage:lint"))]

  private def reuse = job("reuse lint", "reuse", "lint")

  private def alibi = job("rake lint:alibi", *rake("lint:alibi"))

  private def typed
    return [] unless @check.typed?

    [job("steep check", "bundle", "exec", "steep", "check"), job("rake lint:rbs", *rake("lint:rbs"))]
  end

  private def documented
    @check.documented? ? [job("rake rdoc:coverage", *rake("rdoc:coverage"))] : []
  end

  private def package = job("rake package:check", *rake("package:check"))
end
