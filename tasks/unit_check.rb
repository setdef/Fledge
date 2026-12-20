# frozen_string_literal: true

require_relative "parallel_runs"
require_relative "test_passes"
require_relative "test_tiers"
require_relative "used_code"

# The unit tests that the fast check before a push runs, as a step
# (tasks/check_steps.rb), where it keeps their passes: each unit test file
# whose pass on this computer no longer holds (TestPasses), in a process
# of its own forked from one that has loaded the test helper
# (tasks/file_forks.rb), so that a file's record holds what its own tests
# ran, with every Ruby of the step writing the code it uses into a folder
# (tasks/used_code.rb).
class UnitCheck
  # The script that runs each file in a process of its own.
  FORKS = File.expand_path("file_forks.rb", __dir__)

  # Whether the check can keep the passes of the unit tests of the
  # repository at +root+: this Ruby forks (+forks+), which Windows' can't,
  # and +root+'s path has no space, at which Ruby splits RUBYOPT.
  def self.possible?(root, forks: Process.respond_to?(:fork)) = forks && !root.match?(/\s/)

  # The record of the passes of the unit tests of the repository at
  # +root+. A unit test reads any file, those no integration test reads
  # among them, so the record ignores none, and it holds to every file a
  # test that listed a folder of code or started a process about the
  # repository (TestPasses).
  def self.passes(root) = TestPasses.new(root:, store: TestPasses::UNIT, environment: TestPasses.environment(nil), whole: true)

  # The unit tests of the repository at +root+, those whose pass +passes+
  # (TestPasses) says holds left out, writing the code they use into the
  # folder +used_code+.
  def initialize(root:, passes:, used_code:)
    @root = root
    @passes = passes
    @used_code = used_code
  end

  # The unit test files the step runs, relative to the repository.
  def files = @files ||= TestTiers.files(:unit, @root).select { |file| @passes.runs?(file) }

  # The unit test files whose pass holds.
  def reused = TestTiers.files(:unit, @root) - files

  # The step, run from the repository as rake test is, with Ruby's flags
  # as rake test gives them; none when every pass holds.
  def jobs
    return [] if files.empty?

    environment = UsedCode.environment(@used_code, runner: "none", root: @root)
    command = ["bundle", "exec", "ruby", "-w", "-I#{%w[lib test .].join(File::PATH_SEPARATOR)}", FORKS, *files.map { |file| File.join(@root, file) }]
    [ParallelRuns::Job.new(name: "the unit tests of #{files.size} file(s), each in a process of its own", command: [environment, *command])]
  end
end
