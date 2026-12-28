# frozen_string_literal: true

# Whether a run of ci.yml is one by which Cutter's build cop judges a commit.
#
# The cop starts runs with workflow_dispatch, and takes a job that passed
# there for one that did its work (Cutter's docs/reference/build-cop.md,
# "What your workflow needs"). A check left out of such a run could have it
# revert a good commit, so the plan leaves none out (CIPlan::Whole).
#
# It tries a commit on a branch named bisect/ and the commit's SHA. It also
# starts a run on a red branch once it has taken a commit back there. Cutter
# starts others, such as the one that releases what waited for a version to
# come out, and those are planned as a push's are.
class JudgingRun
  # What the names of the branches start with on which the cop tries commits.
  TRIAL = "bisect/"

  # The events whose runs Cutter judges a branch by. GitHub also lists a
  # fork's pull request from a branch of the same name.
  EVENTS = %w[push workflow_dispatch].freeze

  # The conclusions that say nothing of the branch, as when a newer push
  # replaced a run that waited.
  UNTOLD = %w[cancelled skipped].freeze

  # How many of the branch's finished runs are asked for, the newest first.
  ASKED = 50

  # +github+ is a GitHubAPI for the repository, +event+ the event that
  # started the run, and +branch+ the branch or tag it is for.
  def initialize(github:, event:, branch:)
    @github = github
    @event = event
    @branch = branch
  end

  # Why the run may judge a commit, to follow a colon, or nil when it
  # doesn't. Where that can't be told, it says so, since a check too many
  # costs minutes, and one too few a good commit.
  def reason
    return unless @event == "workflow_dispatch"
    return "the build cop tries a commit on #{@branch}" if @branch.start_with?(TRIAL)

    of_the_branch(finished_runs)
  rescue => e
    "whether #{@branch} is red can't be told: #{e.message} (#{e.class})"
  end

  private def of_the_branch(runs)
    return if runs.empty?

    newest = runs.find { |run| tells?(run) } or return "none of the newest runs of #{@branch} says whether it is red"
    "#{newest.fetch('html_url')}, the newest finished run of #{@branch}, ended as #{newest.fetch('conclusion')}" unless newest.fetch("conclusion") == "success"
  end

  # Whether +run+ says anything of the branch. One canceled as it ran again
  # had an attempt before that may have failed.
  private def tells?(run) = !UNTOLD.include?(run.fetch("conclusion")) || run.fetch("run_attempt") > 1

  private def finished_runs
    @github.get("actions/workflows/ci.yml/runs", branch: @branch, status: "completed", per_page: ASKED).fetch("workflow_runs")
      .select { |run| EVENTS.include?(run.fetch("event")) }
  end
end
