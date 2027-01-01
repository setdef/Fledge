# frozen_string_literal: true

require "open3"
require_relative "github_api"
require_relative "plan_base"
require_relative "red_branch"
require_relative "unreleased_entries"

# The run of ci.yml that covers another's checks, so that what waits for a
# version to come out is checked once.
#
# When Cutter has published a version, it starts a run for what waited, and a
# push's run of the same commits can wait then too. The prepare job of the
# one that begins first makes the next version, and the other's makes none.
# The other would do every check of a release and release nothing, and so
# would the run of a push that comes while the version is being checked.
# ci.yml cancels such a run before it plans anything, and GitHub, Cutter, and
# the plan take a canceled run for neither a pass nor a failure.
#
# A run is covered only when a run that does its checks is sure to end or to
# start, whatever becomes of the version: one that comes out has Cutter start
# a run for what the changelog lists since, and one that doesn't has the build
# cop take it back, and start a run of the branch (Cutter's
# docs/reference/release.md). Where that can't be told, the run isn't covered,
# since checks done twice cost only minutes.
#
#   ruby tasks/covering_run.rb
#
# says on standard output and in the job's summary (GITHUB_STEP_SUMMARY) why
# the run is covered, or that it isn't, and writes covered=true to
# GITHUB_OUTPUT when it is. ci.yml runs it only for a first attempt whose
# prepare job made no version. It reads GITHUB_REPOSITORY, GITHUB_REF_NAME,
# GITHUB_API_URL, and GH_TOKEN.
class CoveringRun
  # Whom the commits that Cutter makes are by.
  AUTHOR = "41898282+github-actions[bot]@users.noreply.github.com"

  # The subject of the commit that Cutter makes for a release, with its tag.
  RELEASE = /\Achore: release (v\d\S*)$/

  # What that commit's message says of the run that made it.
  MAKER = %r{/actions/runs/(\d+) made this commit\.$}

  # A +commit+ that Cutter made for a release, its +tag+, and the ID of the
  # +run+ that made it.
  Version = Data.define(:commit, :tag, :run)

  # +github+ is a GitHubAPI for the repository, +git+ answers git's output
  # for its arguments, and +branch+ is the one the run is for.
  def initialize(github:, git:, branch:)
    @github = github
    @git = git
    @branch = branch
  end

  # Why the run of HEAD is covered, as a sentence without its period, or nil
  # when it isn't.
  def reason
    version = newest_version or return
    run = @github.get("actions/runs/#{version.run}")
    return if !covers?(run) || checks_whatever_goes_on?

    checked = "#{run.fetch('html_url')} checks #{version.tag}"
    comparison = @github.get("compare/#{version.commit}...#{head}")
    case comparison.fetch("status")
    when "behind", "identical" then "#{checked}, which has this run's commit in it"
    when "ahead"
      "#{checked}, and Cutter starts a run once that is out, to release what this run's commit lists in the changelog" if waits?(version, comparison.fetch("commits"))
    end
  end

  private def newest_version
    newest = @github.get("commits", sha: @branch, author: AUTHOR, per_page: 1).first or return
    message = newest.dig("commit", "message")
    tag = message[RELEASE, 1]
    run = message[MAKER, 1]
    Version.new(commit: newest.fetch("sha"), tag:, run:) if tag && run
  end

  # Once an attempt has failed, the commits since may have the repair.
  private def covers?(run)
    run.fetch("status") != "completed" && run.fetch("run_attempt") == 1 && run.fetch("head_branch") == @branch
  end

  # Whether the run has a purpose that no other run serves: to show a red
  # branch green, to let the build cop judge a commit, which it does on a red
  # branch, or to prove a commit that a person is about to tag.
  private def checks_whatever_goes_on?
    @git.call("log", "-1", "--format=%s").match?(PlanBase::TAGGED_BY_HAND) || RedBranch.new(github: @github, branch: @branch).reason
  end

  # Whether Cutter starts a run for HEAD, which is +later+ commits after
  # +version+, once that is out. It looks for what waits after it makes the
  # tag, so a commit that the tag comes before may have been pushed too late.
  private def waits?(version, later)
    later.none? { |commit| commit.dig("commit", "message").include?("This reverts commit #{version.commit}") } &&
      lists_something_new?(version) && !tagged?(version)
  end

  private def lists_something_new?(version)
    released = changelog_of(version)
    UnreleasedEntries.new(@git.call("show", "HEAD:CHANGELOG.md")).to_a.any? { |entry| !released.include?(entry.line) }
  end

  # GitHub lists each tag that starts with the version's.
  private def tagged?(version)
    @github.get("git/matching-refs/tags/#{version.tag}").any? { |tag| tag.fetch("ref") == "refs/tags/#{version.tag}" }
  end

  # From GitHub, since a fetch of one commit would cut off the history of a
  # clone that somebody tries this in. GitHub leaves the text out of its
  # answer for a file over 1 MB.
  private def changelog_of(version)
    file = @github.get("contents/CHANGELOG.md", ref: version.commit)
    raise "GitHub gave no text for CHANGELOG.md at #{version.commit}" unless file.fetch("encoding") == "base64"

    file.fetch("content").unpack1("m").force_encoding(Encoding::UTF_8)
  end

  private def head = @git.call("rev-parse", "HEAD").strip
end

if $PROGRAM_NAME == __FILE__
  git = lambda do |*arguments|
    out, error, status = Open3.capture3("git", *arguments)
    raise "git #{arguments.join(' ')} failed: #{error}" unless status.success?

    out
  end
  github = GitHubAPI.new(repository: ENV.fetch("GITHUB_REPOSITORY"), token: ENV.fetch("GH_TOKEN"), api: ENV.fetch("GITHUB_API_URL", "https://api.github.com"))
  begin
    reason = CoveringRun.new(github:, git:, branch: ENV.fetch("GITHUB_REF_NAME")).reason
    told = reason ? "This run is canceled before it checks anything: #{reason}." : "No other run covers this one's checks."
  rescue => e
    told = "This run does its checks, since it can't be told whether another covers them: #{e.message} (#{e.class})"
  end
  puts told
  File.write(ENV.fetch("GITHUB_STEP_SUMMARY"), "#{told}\n", mode: "a") if ENV["GITHUB_STEP_SUMMARY"]
  File.write(ENV.fetch("GITHUB_OUTPUT"), "covered=true\n", mode: "a") if reason && ENV["GITHUB_OUTPUT"]
end
