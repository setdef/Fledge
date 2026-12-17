# frozen_string_literal: true

require_relative "parallel_runs"
require_relative "used_code"

# The integration tests that the fast check before a push (bin/check,
# tasks/check.rake) runs, as a step (tasks/check_steps.rb): in a lane of
# their own, or, for those that need the desktop to themselves, one at a
# time after every lane. They run through rake test:integration, as the
# gate runs the tier, so a failure here is the failure the gate finds. A
# test that needs what this computer lacks (a built runtime, a Simulator,
# another system's tools) skips itself with a message that says what, and
# tasks/skip_summary.rb lists each file's skips at the end of the run, so
# that the person pushing knows only CI runs them.
class IntegrationCheck
  # The record of used code that every Ruby of the run loads, and its
  # Minitest plugin, which the test processes load before the tests.
  USED_CODE = File.expand_path("used_code.rb", __dir__)
  USED_CODE_TESTS = File.expand_path("used_code_tests.rb", __dir__)

  # A run of the +files+, paths relative to the repository, or absolute,
  # that build apps from the runtimes in the folder +runtimes+, when it is
  # named, as FLEDGE_RUNTIME_DIR names it to them, and whose Ruby
  # processes write the code they use into the folder +used_code+, when it
  # is named (tasks/used_code.rb).
  def initialize(files:, runtimes: nil, used_code: nil)
    @files = files
    @runtimes = runtimes
    @used_code = used_code
  end

  # The step that runs the files, for ParallelRuns: an environment that
  # names them, and the runtimes' folder, to rake, then the command.
  def job
    env = { "TEST" => @files.join(","), "FLEDGE_SKIP_SUMMARY" => "1" }
    env["FLEDGE_RUNTIME_DIR"] = @runtimes if @runtimes
    # RUBYOPT splits its options at spaces, and quotes nothing, so a
    # checkout whose path holds one records nothing, and every file runs.
    if @used_code && !USED_CODE.match?(/\s/)
      env.merge!(used_code)
      env["TEST"] = [USED_CODE_TESTS, *@files].join(",")
    end
    ParallelRuns::Job.new(name: "rake test:integration on #{description}", command: [env, "bundle", "exec", "rake", "test:integration"])
  end

  private def used_code
    {
      UsedCode::OUT => @used_code,
      UsedCode::ROOT => File.expand_path("..", __dir__),
      UsedCode::RUBY => RbConfig.ruby,
      # A test that runs this step runs it inside a test of its own.
      UsedCode::RUNNER => nil,
      UsedCode::TEST => nil,
      "RUBYOPT" => ["-r#{USED_CODE}", ENV.fetch("RUBYOPT", nil)].compact.join(" "),
    }
  end

  private def description = @files.one? ? @files.first : "#{@files.size} file(s)"
end
