# frozen_string_literal: true

require_relative "github_api"

# The runs of ci.yml in which a check passed, and the artifacts a run's
# other legs upload while it goes on, read from GitHub's API.
#
# A leg of ci.yml that finishes a check uploads an artifact named for the
# check and the digest of the files it read (+marker+, StepInputs), on a
# run for trunk or a release branch. Another run whose check reads the same files finds
# that artifact by its name (GitHub lists a repository's artifacts by
# name) and does not do the check again; its log names the run. Only a
# run for one of ProvingBranches, of this repository, counts: a pull
# request's workflow is the pull request's own, and could upload any name.
#
# The legs of one run are one matrix, so a leg cannot wait for another
# as a job waits for a job it needs. A leg that needs another's artifact,
# such as a Windows leg the Windows runtime the x86_64 Linux leg builds,
# waits for it to be listed (+wait+), and then downloads it. The wait also
# asks whether the job that uploads it has ended, and fails at once when it
# has without it, as a job no runner took has. A failure of another kind
# in the other leg cancels the waiting one (strategy.fail-fast).
class PassedSteps
  # The artifact's name for +check+ passed on files whose digest is
  # +digest+.
  def self.marker(check, digest)
    "passed-#{check}-#{digest}"
  end

  # +github+ is a GitHubAPI for the repository; +run+ is this run's ID,
  # which never counts as an earlier run; +branches+ are those whose runs
  # count (ProvingBranches.of); +clock+ and +nap+ stand in for
  # the time and sleep.
  def initialize(github:, run:, branches:, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }, nap: -> (seconds) { sleep(seconds) })
    @github = github
    @run = run.to_s
    @branches = branches
    @clock = clock
    @nap = nap
  end

  # The ID of the newest other run for the branches that uploaded +name+ and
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

  # Waits until this run lists an artifact named +name+, which the job
  # named +job+ uploads, asking every +every+ seconds, for at most +limit+
  # seconds. Raises when the job has ended without it, or the run has no
  # such job, or the limit passes.
  def wait(name, job:, limit:, every: 10)
    deadline = @clock.call + limit
    loop do
      ended = conclusion_of(job)
      return if listed?(name)
      raise "A job this one waits for ended without its artifact: #{job} ended as #{ended}, and run #{@run} lists no #{name}" if ended
      raise "no artifact #{name} in run #{@run} after #{limit} seconds" if @clock.call >= deadline

      @nap.call(every)
    end
  end

  # How the job named +job+ in this run ended (its conclusion), or nil
  # while it has not. It is read before the artifact is, since a job that
  # ended uploaded all it ever will.
  private def conclusion_of(job)
    found = @github.all("actions/runs/#{@run}/jobs", "jobs", filter: "latest").find { |each| each["name"] == job }
    raise "run #{@run} has no job named #{job}" unless found

    found["conclusion"] if found["status"] == "completed"
  end

  private def listed?(name)
    @github.get("actions/runs/#{@run}/artifacts", name:).fetch("artifacts").any? { |artifact| !artifact["expired"] }
  end

  private def counts?(artifact)
    run = artifact.fetch("workflow_run", nil) || {}
    !artifact["expired"] && @branches.include?(run["head_branch"]) && run["id"].to_s != @run &&
      !run["repository_id"].nil? && run["repository_id"] == run["head_repository_id"]
  end
end
