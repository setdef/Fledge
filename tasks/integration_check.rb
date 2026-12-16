# frozen_string_literal: true

require_relative "parallel_runs"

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
  # A run of the +files+, paths relative to the repository, or absolute,
  # that build apps from the runtimes in the folder +runtimes+, when it is
  # named, as FLEDGE_RUNTIME_DIR names it to them.
  def initialize(files:, runtimes: nil)
    @files = files
    @runtimes = runtimes
  end

  # The step that runs the files, for ParallelRuns: an environment that
  # names them, and the runtimes' folder, to rake, then the command.
  def job
    env = { "TEST" => @files.join(","), "FLEDGE_SKIP_SUMMARY" => "1" }
    env["FLEDGE_RUNTIME_DIR"] = @runtimes if @runtimes
    ParallelRuns::Job.new(name: "rake test:integration on #{description}", command: [env, "bundle", "exec", "rake", "test:integration"])
  end

  private def description = @files.one? ? @files.first : "#{@files.size} file(s)"
end
