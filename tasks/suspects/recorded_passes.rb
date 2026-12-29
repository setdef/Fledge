# frozen_string_literal: true

require_relative "../passed_steps"

# Where each check of ci.yml last passed, by the artifact that
# records a pass (.github/actions/passed). A leg does several checks, and a
# check that passed in a leg that failed later left its artifact too, so a
# red run counts here. A check that a green run reused has had no change to
# its files since the run it was reused from.
#
# Every check had passed before the last release, so nothing older counts.
# A run that an account canceled isn't asked, since GitHub lists it among
# all those that a newer push replaced: a check that passed in one is said
# to have last passed earlier.
class Suspects
  class RecordedPasses
    # The conclusions of the runs whose passes count.
    CONCLUSIONS = %w[success failure].freeze

    # How many of the newest runs of each conclusion are asked for.
    ASKED = 50

    # The name of an artifact that records a pass (PassedSteps.marker),
    # which ends with the digest of what the check read (StepInputs#digest).
    MARKER = /\Apassed-(?<check>.+)-\h{24}\z/

    # +github+ is a GitHubAPI for the repository, +branches+ those whose
    # runs count (ProvingBranches.of), +released+ the commit of the last
    # release (PlanBase#released), and +commits+ the SHAs of the commits
    # since, newest first.
    def initialize(github:, branches:, released:, commits:)
      @github = github
      @branches = branches
      @released = released
      @commits = commits
    end

    # The commit that +check+ last passed at.
    def commit_for(check) = passes.fetch(check, @released)

    private def passes
      @passes ||= runs.each_with_object({}) do |run, found|
        @github.all("actions/runs/#{run.fetch('id')}/artifacts", "artifacts").each do |artifact|
          check = artifact.fetch("name")[MARKER, :check]
          found[check] ||= run.fetch("head_sha") if check
        end
      end
    end

    # The branches' finished runs of the commits since the last release, those of
    # the newest commits first.
    private def runs
      @branches.product(CONCLUSIONS).flat_map { |branch, status| @github.get("actions/workflows/ci.yml/runs", branch:, status:, per_page: ASKED).fetch("workflow_runs") }
        .select { |run| run.fetch("event") != "pull_request" && @commits.include?(run.fetch("head_sha")) }
        .sort_by { |run| @commits.index(run.fetch("head_sha")) }
    end
  end
end
