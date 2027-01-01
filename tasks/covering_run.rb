# frozen_string_literal: true

require_relative "github_api"
require_relative "judging_run"

# The run of ci.yml that covers another's checks, so that no commit is
# checked twice for one release.
#
# Cutter makes one version at a time, and the run whose prepare job makes it
# does every check of a release on each commit that the version has. Another
# run of such a commit would repeat them and release nothing, so ci.yml
# cancels it before it plans anything. GitHub, Cutter, and the plan take a
# canceled run for neither a pass nor a failure.
#
# A commit that came after the version is checked by its own run. So is any
# commit when it can't be told whether another run covers it, since checks
# done twice cost only minutes.
#
#   ruby tasks/covering_run.rb
#
# says on standard output and in the job's summary (GITHUB_STEP_SUMMARY) why
# the run is covered, or that it isn't, and writes covered=true to
# GITHUB_OUTPUT when it is. ci.yml runs it only for a first attempt whose
# prepare job didn't make a version. It reads GITHUB_REPOSITORY, GITHUB_REF_NAME,
# GITHUB_SHA, GITHUB_EVENT_NAME, GITHUB_API_URL, and GH_TOKEN.
class CoveringRun
  # Whom the commits that Cutter makes are by. Workflows of Fledge's commit as
  # the same bot, such as the one that moves pins.
  AUTHOR = "41898282+github-actions[bot]@users.noreply.github.com"

  # How many of the bot's commits are asked for, the newest first. Cutter's
  # last one for a release is among them unless as many moves of pins came
  # while the version was checked.
  ASKED = 50

  # The subject of the commit that Cutter makes for a release, with its tag.
  RELEASE = /\Achore: release (v\d\S*)$/

  # What that commit's message says of the run that made it.
  MAKER = %r{/actions/runs/(\d+) made this commit\.$}

  # A +commit+ that Cutter made for a release, its +tag+, and the ID of the
  # +run+ that made it.
  Version = Data.define(:commit, :tag, :run) do
    # The Version that +commit+, one of GitHub's answers, was made for, or nil.
    def self.of(commit)
      message = commit.dig("commit", "message")
      tag = message[RELEASE, 1]
      run = message[MAKER, 1]
      new(commit: commit.fetch("sha"), tag:, run:) if tag && run
    end
  end

  # +github+ is a GitHubAPI for the repository, and +event+, +branch+, and
  # +commit+ are what started the run that may be covered, and what it is for.
  def initialize(github:, event:, branch:, commit:)
    @github = github
    @event = event
    @branch = branch
    @commit = commit
  end

  # Why the run is covered, as a sentence without its period, or nil when it
  # isn't.
  def reason
    version = newest_version or return
    run = @github.get("actions/runs/#{version.run}")
    return if !checks?(run) || !in?(version) || judges?

    "#{run.fetch('html_url')} checks #{version.tag}, which has this run's commit in it"
  end

  private def newest_version
    @github.get("commits", sha: @branch, author: AUTHOR, per_page: ASKED).lazy.filter_map { |commit| Version.of(commit) }.first
  end

  private def checks?(run) = run.fetch("status") != "completed" && run.fetch("head_branch") == @branch

  # GitHub lists the files that differ on the first page alone, and only the
  # status is read here.
  private def in?(version)
    %w[behind identical].include?(@github.get("compare/#{version.commit}...#{@commit}", per_page: 1, page: 2).fetch("status"))
  end

  # The build cop can take a version back while its run goes on, and GitHub can
  # start the cop's own run on the commit before that revert.
  private def judges? = JudgingRun.new(github: @github, event: @event, branch: @branch).reason
end

if $PROGRAM_NAME == __FILE__
  github = GitHubAPI.new(repository: ENV.fetch("GITHUB_REPOSITORY"), token: ENV.fetch("GH_TOKEN"), api: ENV.fetch("GITHUB_API_URL", "https://api.github.com"))
  begin
    reason = CoveringRun.new(github:, event: ENV.fetch("GITHUB_EVENT_NAME"), branch: ENV.fetch("GITHUB_REF_NAME"), commit: ENV.fetch("GITHUB_SHA")).reason
    told = reason ? "This run is canceled before it checks anything: #{reason}." : "No other run covers this one's checks."
  rescue => e
    told = "This run does its checks, since it can't be told whether another covers them: #{e.message} (#{e.class})"
  end
  puts told
  File.write(ENV.fetch("GITHUB_STEP_SUMMARY"), "#{told}\n", mode: "a") if ENV["GITHUB_STEP_SUMMARY"]
  File.write(ENV.fetch("GITHUB_OUTPUT"), "covered=true\n", mode: "a") if reason && ENV["GITHUB_OUTPUT"]
end
