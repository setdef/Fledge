# frozen_string_literal: true

# The integration tests that the fast check before a push (bin/check,
# tasks/check.rake) runs: the files the commits change. They run through
# rake test:integration, as the gate runs the tier, so a failure here is
# the failure the gate finds. A test that needs what this computer lacks
# (a built runtime, a Simulator, another system's tools) skips itself
# with a message that says what, and tasks/skip_summary.rb lists each
# file's skips at the end of the run, so that the person pushing knows
# only CI runs them.
class IntegrationCheck
  # A run of the +files+, paths relative to +root+, the repository, or absolute.
  def initialize(root:, files:)
    @root = root
    @files = files
  end

  # Runs the files and says whether every test that ran passed.
  def call
    puts "Integration tests the commits change: #{@files.join(', ')}"
    env = { "TEST" => @files.join(","), "FLEDGE_SKIP_SUMMARY" => "1" }
    system(env, "bundle", "exec", "rake", "test:integration", chdir: @root) || false
  end
end
