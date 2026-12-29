# frozen_string_literal: true

# The commits a run of ci.yml is compared with, to plan what it checks
# (tasks/ci_plan.rb): one for what its commits changed (#compared), and one
# for what the next release would list (#released).
#
# A run for a branch is compared with the commit of the newest green run
# before it, trunk's or a release branch's (ProvingBranches), not with the
# commit before its push. GitHub
# replaces a run that waits when a newer push comes, and a red run ends
# before it has done all it planned, so a comparison with the commit
# before would leave what those runs missed to no run at all (issue 406).
# A green run was itself compared with the green run before it, so
# everything up to its commit has been checked.
#
# Nothing here falls back to a comparison that plans less: without a green
# run to compare with, it takes the last release, which plans more, and
# without an answer it can read, it raises.
class PlanBase
  # No commit to compare with can be told, and why.
  class Error < StandardError; end

  # A +commit+ to compare with, and what it is, to follow its SHA in a
  # sentence.
  Base = Data.define(:commit, :what) do
    def to_s = "#{commit}, #{what}"
  end

  # The events whose runs of ci.yml check trunk's own commits. A pull
  # request from a fork's branch named trunk is listed as trunk's too.
  EVENTS = %w[push workflow_dispatch].freeze

  # The subject of a commit that a person releases by a tag, as 1.0.0 is,
  # which ci.yml gives a concurrency group of its own. The subject of the
  # commit that Cutter makes for a release has a v before the version.
  TAGGED_BY_HAND = /\Achore: release \d/

  # How many of a branch's green runs are asked for, the newest first.
  ASKED = 50

  # Whether a first commit comes before a second in its history, by the
  # status of GitHub's comparison of the two.
  BEFORE = { "ahead" => true, "identical" => false, "behind" => false, "diverged" => false }.freeze

  # +branches+ are those whose green runs count (ProvingBranches.of);
  # +event+ is the event that started the run, and +tag+ whether a tag's
  # push did; +git+ answers git's output for its arguments, and raises when
  # git fails; +github+ is a GitHubAPI for the repository.
  def initialize(git:, github:, branches:, event:, tag: false)
    @git = git
    @github = github
    @branches = branches
    @event = event
    @tag = tag
  end

  # The Base whose changes since the run checks, its commit fetched from
  # origin: a pull request's, the commit it merges into; a tag's, the last
  # release, so that the release the tag makes is checked against what
  # people have; a TAGGED_BY_HAND commit's, the same, so that its run on
  # trunk, which passes before anyone tags it, has checked all that the tag's
  # run will; any other's, the commit of the branches' newest green run among
  # HEAD's ancestors, or the last release when there is none. Raises Error
  # when GitHub's answer can't be read or origin doesn't give the commit.
  def compared
    told do
      next merged_into if pull_request?
      next last_release if @tag || tagged_by_hand?

      newest_green || last_release.with(what: "#{last_release.what}, since none of #{@branches.join("'s or ")}'s newest green runs is of a commit before this one")
    end
  end

  # The Base whose changelog says which entries are new, as Cutter judges
  # what a run would release: the last release. A pull request's run
  # releases nothing, so it answers for the entries the pull request adds.
  # Raises Error as #compared does.
  def released = told { pull_request? ? merged_into : last_release }

  # +commit+, whose workflow the run has, fetched from origin when it isn't
  # HEAD (StepInputs reads its steps). Raises Error as #compared does.
  def workflow_of(commit)
    told do
      fetch(commit) unless commit == head
      commit
    end
  end

  private def told
    yield
  rescue => e
    raise Error, "can't tell which commit to compare this run's with: #{e.message} (#{e.class})"
  end

  private def tagged_by_hand? = @git.call("log", "-1", "--format=%s").match?(TAGGED_BY_HAND)

  private def pull_request? = @event == "pull_request"

  private def merged_into = Base.new(commit: @git.call("rev-parse", "HEAD^1").strip, what: "the commit this pull request merges into")

  # A run of HEAD's own commit is passed over, so that a second run of it
  # checks what the first did.
  private def newest_green
    run = @branches.lazy.flat_map { |branch| green_runs(branch) }.find { |green| before?(green.fetch("head_sha")) } or return

    commit = run.fetch("head_sha")
    fetch(commit)
    Base.new(commit:, what: "the commit of #{run.fetch('head_branch')}'s newest green run before it, #{run.fetch('html_url')}")
  end

  private def green_runs(branch)
    @github.get("actions/workflows/ci.yml/runs", branch:, status: "success", per_page: ASKED).fetch("workflow_runs")
      .select { |run| EVENTS.include?(run.fetch("event")) }
  end

  # The plan's checkout holds too little history to ask git. GitHub lists
  # the files that differ on the first page alone, and only the status is
  # read here.
  private def before?(commit)
    BEFORE.fetch(@github.get("compare/#{commit}...#{head}", per_page: 1, page: 2).fetch("status"))
  end

  # The newest of Fledge's releases of a commit before HEAD, which isn't
  # the newest of all when the build cop runs CI again on an older commit,
  # CI runs again on a released one, or the run is for a release branch.
  # Neither a draft nor a pre-release is one of them.
  private def last_release
    @last_release ||= begin
      tag = releases.find { |name| before?(name) } or raise "none of the releases that CHANGELOG.md has a heading for is of a commit before this one"
      fetch("refs/tags/#{tag}")
      Base.new(commit: @git.call("rev-parse", "FETCH_HEAD^{commit}").strip, what: "the last release, #{tag}")
    end
  end

  # The tags of the releases that HEAD's changelog has a heading for, newest
  # first. A commit's changelog has one for each release before it, so this
  # leaves out the releases since, which can be hundreds for an older version,
  # before GitHub is asked to compare a commit with each.
  private def releases
    changelog = @git.call("show", "HEAD:CHANGELOG.md")
    @github.list("releases").reject { |release| release.fetch("draft") || release.fetch("prerelease") }.map { |release| release.fetch("tag_name") }
      .select { |tag| changelog.include?("\n## [#{tag.delete_prefix('v')}]") }
  end

  private def head = @head ||= @git.call("rev-parse", "HEAD").strip

  private def fetch(ref) = @git.call("fetch", "-q", "--depth=1", "origin", ref)
end
