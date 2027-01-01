# frozen_string_literal: true

require_relative "github_api"
require_relative "judging_run"

# The run of ci.yml that covers another's checks, so that no commit is
# checked twice for one release.
#
# Cutter makes one version at a time, and the run whose prepare job makes it
# does every check of a release on each commit that the version has. Another
# run of such a commit would repeat them and release nothing, so ci.yml
# cancels it: one that began after the version was made cancels itself before
# it plans anything, and the run that makes the version cancels those of
# pushes that began before. GitHub, Cutter, and the plan take a canceled run
# for neither a pass nor a failure.
#
# A commit that came after the version is checked by its own run. So is any
# commit when it can't be told whether another run covers it, since checks
# done twice cost only minutes.
#
#   ruby tasks/covering_run.rb
#
# says on standard output and in the job's summary (GITHUB_STEP_SUMMARY)
# which runs are to be canceled, and why, and writes their IDs, if any, to
# GITHUB_OUTPUT as cancel=ID ID. ci.yml runs it only for a first attempt. It
# reads GITHUB_RUN_ID, GITHUB_REPOSITORY, GITHUB_REF_NAME, GITHUB_SHA,
# GITHUB_EVENT_NAME, GITHUB_API_URL, and GH_TOKEN.
class CoveringRun
  # Whom the commits that Cutter makes are by. Workflows of Fledge's commit as
  # the same bot, such as the one that moves pins.
  AUTHOR = "41898282+github-actions[bot]@users.noreply.github.com"

  # How many of the bot's commits, and of the runs that pushes started, are
  # asked for, the newest first. Cutter's last commits for releases are among
  # them unless as many moves of pins came while a version was checked.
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
      new(commit: commit.fetch("sha"), tag:, run: Integer(run)) if tag && run
    end

    def made_by?(id) = run == id
  end

  # The IDs of the +runs+ whose checks the run of a version covers, and +why+,
  # as a sentence.
  Covered = Data.define(:runs, :why)

  # +github+ is a GitHubAPI for the repository, +run+ the ID of this run, and
  # +event+, +branch+, and +commit+ what started it, and what it is for.
  def initialize(github:, run:, event:, branch:, commit:)
    @github = github
    @run = run
    @event = event
    @branch = branch
    @commit = commit
  end

  # The Covered runs to cancel, or nil when there are none: this one, or those
  # that it covers when it made the newest version.
  def covered
    version = versions.first or return
    version.made_by?(@run) ? repeated_by_pushes(version) : repeated_here(version)
  end

  private def repeated_here(version)
    maker = @github.get("actions/runs/#{version.run}")
    return if !checks?(maker) || !in?(version, @commit) || judges?

    Covered.new(runs: [@run], why: "This run is canceled before it checks anything: #{maker.fetch('html_url')} checks #{version.tag}, which has this run's commit in it.")
  end

  # A run that runs again is left out, since the build cop judges by it, and so
  # is one that made a version, which it may still be publishing.
  private def repeated_by_pushes(version)
    runs = pushed.select { |run| run.fetch("status") != "completed" && run.fetch("run_attempt") == 1 }
      .reject { |run| versions.any? { |made| made.made_by?(run.fetch("id")) } }
      .select { |run| in?(version, run.fetch("head_sha")) }
    return if runs.empty?

    Covered.new(runs: runs.map { |run| run.fetch("id") }, why: "This run checks #{version.tag}, which has the commits of these runs in it, so they are canceled: #{runs.map { |run| run.fetch('html_url') }.join(', ')}.")
  end

  # Newest first.
  private def versions
    @versions ||= @github.get("commits", sha: @branch, author: AUTHOR, per_page: ASKED).filter_map { |commit| Version.of(commit) }
  end

  private def pushed = @github.get("actions/workflows/ci.yml/runs", branch: @branch, event: "push", per_page: ASKED).fetch("workflow_runs")

  private def checks?(run) = run.fetch("status") != "completed" && run.fetch("head_branch") == @branch

  # GitHub lists the files that differ on the first page alone, and only the
  # status is read here.
  private def in?(version, commit)
    %w[behind identical].include?(@github.get("compare/#{version.commit}...#{commit}", per_page: 1, page: 2).fetch("status"))
  end

  # The build cop can take a version back while its run goes on, and GitHub can
  # start the cop's own run on the commit before that revert.
  private def judges? = JudgingRun.new(github: @github, event: @event, branch: @branch).reason
end

if $PROGRAM_NAME == __FILE__
  github = GitHubAPI.new(repository: ENV.fetch("GITHUB_REPOSITORY"), token: ENV.fetch("GH_TOKEN"), api: ENV.fetch("GITHUB_API_URL", "https://api.github.com"))
  begin
    covered = CoveringRun.new(github:, run: Integer(ENV.fetch("GITHUB_RUN_ID")), event: ENV.fetch("GITHUB_EVENT_NAME"), branch: ENV.fetch("GITHUB_REF_NAME"), commit: ENV.fetch("GITHUB_SHA")).covered
    told = covered&.why || "This run does its checks, and cancels no other run."
  rescue => e
    told = "This run does its checks, since it can't be told whether another repeats them: #{e.message} (#{e.class})"
  end
  puts told
  File.write(ENV.fetch("GITHUB_STEP_SUMMARY"), "#{told}\n", mode: "a") if ENV["GITHUB_STEP_SUMMARY"]
  File.write(ENV.fetch("GITHUB_OUTPUT"), "cancel=#{covered.runs.join(' ')}\n", mode: "a") if covered && ENV["GITHUB_OUTPUT"]
end
