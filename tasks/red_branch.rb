# frozen_string_literal: true

# Whether a branch is red, by the newest finished run of ci.yml there that
# says so, as Cutter judges a branch.
class RedBranch
  # The events whose runs Cutter judges a branch by. GitHub also lists a
  # fork's pull request from a branch of the same name.
  EVENTS = %w[push workflow_dispatch].freeze

  # The conclusions that say nothing of the branch, as when a newer push
  # replaced a run that waited.
  UNTOLD = %w[cancelled skipped].freeze

  # How many of the branch's finished runs are asked for, the newest first.
  ASKED = 50

  # +github+ is a GitHubAPI for the repository, and +branch+ the branch's
  # name.
  def initialize(github:, branch:)
    @github = github
    @branch = branch
  end

  # Why the branch may be red, to follow a colon, or nil when it isn't.
  # Where that can't be told, it says so. A branch on which no run has
  # finished isn't red.
  def reason
    runs = finished_runs
    return if runs.empty?

    newest = runs.find { |run| tells?(run) } or return "none of the newest runs of #{@branch} says whether it is red"
    "#{newest.fetch('html_url')}, the newest finished run of #{@branch}, ended as #{newest.fetch('conclusion')}" unless newest.fetch("conclusion") == "success"
  rescue => e
    "whether #{@branch} is red can't be told: #{e.message} (#{e.class})"
  end

  # Whether +run+ says anything of the branch. One canceled as it ran again
  # had an attempt before that may have failed.
  private def tells?(run) = !UNTOLD.include?(run.fetch("conclusion")) || run.fetch("run_attempt") > 1

  private def finished_runs
    @github.get("actions/workflows/ci.yml/runs", branch: @branch, status: "completed", per_page: ASKED).fetch("workflow_runs")
      .select { |run| EVENTS.include?(run.fetch("event")) }
  end
end
