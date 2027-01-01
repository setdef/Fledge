# frozen_string_literal: true

require_relative "red_branch"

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

    RedBranch.new(github: @github, branch: @branch).reason
  end
end
