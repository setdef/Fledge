# frozen_string_literal: true

# The commit that a run of ci.yml is compared with, to plan what its
# commits call for (tasks/ci_plan.rb).
class PlanBase
  # What GitHub gives as the commit before a push that has none, as a new
  # branch's or tag's.
  NO_COMMIT = /\A0+\z/

  # +git+ answers git's output for its arguments, and raises when git
  # fails; +github+ is a GitHubAPI for the repository.
  def initialize(git:, github:)
    @git = git
    @github = github
  end

  # The commit, fetched from origin: for a push to a branch, +before+, the
  # commit before it, or HEAD's parent when there is none or origin no
  # longer has it; for a +tag+'s run, the last release's. A tag's push has
  # no commit before it, and the runs of the commits since that release may
  # have been replaced while they waited, so its parent would leave those
  # commits' apps unchecked. Raises for a tag when that release can't be
  # read.
  def commit(event:, before:, tag:)
    return released if tag
    return "HEAD~1" unless event == "push" && before.match?(/\A\h{40}\z/) && !before.match?(NO_COMMIT)

    begin
      fetch(before)
      before
    rescue RuntimeError
      "HEAD~1"
    end
  end

  private def released
    fetch("refs/tags/#{@github.get('releases/latest').fetch('tag_name')}")
    @git.call("rev-parse", "FETCH_HEAD^{commit}").strip
  end

  private def fetch(ref) = @git.call("fetch", "-q", "--depth=1", "origin", ref)
end
