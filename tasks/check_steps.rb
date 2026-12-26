# frozen_string_literal: true

require_relative "lint_files"
require_relative "parallel_runs"

# The steps of the fast check before a push (bin/check, tasks/check.rake),
# as commands that tasks/parallel_runs.rb runs at once within one time
# limit: every lint and the type checks first, and then each unit test file
# the change calls for (tasks/chosen_tests.rb), as many at once as the
# computer has processors. A step is a command of its own, and not a rake task run in this
# process, so that its output is whole and apart from the others', and so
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
  # them, and where an executable is on the PATH, if it is. +tests+ are
  # the unit test files to run (ChosenTests#files). +environment+ is what
  # the lints that read every file git doesn't ignore start in
  # (UntrackedExcludes).
  def initialize(check:, root:, tests:, lint_files: LintFiles, rubocop_inspects: nil, environment: {})
    @environment = environment
    @check = check
    @root = root
    @test_files = tests
    @lint_files = lint_files
    @rubocop_inspects = rubocop_inspects

    @problems = []
  end

  # Runs the steps with +runs+ (a ParallelRuns) for +seconds+ at most, and
  # answers the results of the steps that ended and the steps that didn't.
  def run(runs, seconds)
    runs.run_within(seconds, lints + tests)
  end

  # A step for each unit test file, which runs it as rake test does.
  def tests
    @tests ||= @test_files.map { |file| ParallelRuns::Job.new(name: file, command: ParallelRuns.test_command([file]), quiet: true) }
  end

  # Every other step, in the order they start.
  def lints
    @lints ||= [*rubocop, *shellcheck, *clang_format, *usage, reuse, alibi, *typed, *documented]
  end

  # What stops the check from running a step it would run, as sentences
  # that name each one.
  def problems
    lints
    @problems
  end

  private def rake(*tasks) = ["bundle", "exec", "rake", *tasks]

  # An empty environment is left out of the command, which is then the
  # program and its arguments alone.
  private def job(name, *command) = ParallelRuns::Job.new(name:, command: command - [{}])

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

  private def reuse = job("reuse lint", @environment, "reuse", "lint")

  private def alibi = job("rake lint:alibi", @environment, *rake("lint:alibi"))

  private def typed
    return [] unless @check.typed?

    [job("steep check", "bundle", "exec", "steep", "check"), job("rake lint:rbs", *rake("lint:rbs"))]
  end

  private def documented
    @check.documented? ? [job("rake rdoc:coverage", *rake("rdoc:coverage"))] : []
  end
end
