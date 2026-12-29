# frozen_string_literal: true

require_relative "../proving_branches"

# Where each job of a workflow last passed on trunk before a commit: in a
# workflow whose jobs each do one check, GitHub's list of a run's jobs says
# which passed, whatever the rest of the run did.
class Suspects
  class JobPasses
    # How many of the workflow's newest runs are asked about.
    ASKED = 50

    # +github+ is a GitHubAPI for the repository, +workflow+ the name of
    # the workflow's file, and +head+ the commit whose run is judged.
    def initialize(github:, workflow:, head:)
      @github = github
      @workflow = workflow
      @head = head
    end

    # The commit of the newest run in which the job named +name+ passed,
    # among those of the commits before +head+, or nil when none did.
    def commit_for(name)
      runs.find { |run| before?(run) && passed?(run, name) }&.fetch("head_sha")
    end

    private def runs
      @github.get("actions/workflows/#{@workflow}/runs", branch: ProvingBranches::TRUNK, status: "completed", per_page: ASKED)
        .fetch("workflow_runs").reject { |run| run.fetch("event") == "pull_request" }
    end

    private def before?(run)
      @github.get("compare/#{run.fetch('head_sha')}...#{@head}", per_page: 1, page: 2).fetch("status") == "ahead"
    end

    private def passed?(run, name)
      @github.all("actions/runs/#{run.fetch('id')}/jobs", "jobs", filter: "latest").any? { |job| job.values_at("name", "conclusion") == [name, "success"] }
    end
  end
end
