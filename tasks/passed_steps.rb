# frozen_string_literal: true

require_relative "github_api"

# The runs of ci.yml in which a check passed, and the artifacts a run's
# other legs upload while it goes on, read from GitHub's API.
#
# A leg of ci.yml that finishes a check uploads an artifact named for the
# check and the digest of the files it read (+marker+, StepInputs), on a
# run for trunk only. Another run whose check reads the same files finds
# that artifact by its name (GitHub lists a repository's artifacts by
# name) and does not do the check again; its log names the run. Only a
# run for trunk, of this repository, counts: a pull request's workflow is
# the pull request's own, and could upload any name.
#
# The legs of one run are one matrix, so a leg cannot wait for another
# as a job waits for a job it needs. A leg that needs another's artifact,
# such as a Windows leg the Windows runtime the x86_64 Linux leg builds,
# waits for it to be listed (+wait+), and then downloads it; a failure in
# the other leg cancels the waiting one (strategy.fail-fast).
class PassedSteps
  # The branch whose runs count.
  TRUNK = "trunk"

  # The artifact's name for +check+ passed on files whose digest is
  # +digest+.
  def self.marker(check, digest)
    "passed-#{check}-#{digest}"
  end

  # +github+ is a GitHubAPI for the repository; +run+ is this run's ID,
  # which never counts as an earlier run; +clock+ and +nap+ stand in for
  # the time and sleep.
  def initialize(github:, run:, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, nap: -> (seconds) { sleep(seconds) })
    @github = github
    @run = run.to_s
    @clock = clock
    @nap = nap
  end

  # The ID of the newest other run for trunk that uploaded +name+ and
  # still holds it, or nil.
  # Asked again for one name, it answers what it found the first time,
  # since several legs' plans share a check (CIPlan.every_leg).
  def run_for(name)
    @found ||= {}
    return @found.fetch(name) if @found.key?(name)

    artifacts = @github.get("actions/artifacts", name:, per_page: 30).fetch("artifacts")
    found = artifacts.find { |artifact| counts?(artifact) }
    @found[name] = found&.dig("workflow_run", "id")&.to_s
  end

  # Waits until this run lists an artifact named +name+, asking every
  # +every+ seconds, for at most +limit+ seconds; raises when it never does.
  def wait(name, limit:, every: 10)
    deadline = @clock.call + limit
    loop do
      return if listed?(name)
      raise "no artifact #{name} in run #{@run} after #{limit} seconds" if @clock.call >= deadline

      @nap.call(every)
    end
  end

  private def listed?(name)
    @github.get("actions/runs/#{@run}/artifacts", name:).fetch("artifacts").any? { |artifact| !artifact["expired"] }
  end

  private def counts?(artifact)
    run = artifact.fetch("workflow_run", nil) || {}
    !artifact["expired"] && run["head_branch"] == TRUNK && run["id"].to_s != @run &&
      !run["repository_id"].nil? && run["repository_id"] == run["head_repository_id"]
  end
end
