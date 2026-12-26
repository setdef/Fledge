# frozen_string_literal: true

require_relative "github_api"
require_relative "passed_steps"

# The commits that could have broken a check of ci.yml: those since the
# check last passed on trunk that touch a file it reads
# (StepInputs#pathspecs).
#
# A run of trunk covers every commit since the last one that passed, so a
# red run's commit is only the newest of those that may be at fault. A
# check that passed in a run that another check turned red left the
# artifact that records it (.github/actions/passed), so the red runs count
# here too, and a check that a green run reused has had no change to its
# files since the run it was reused from.
#
# Before the last release every check had passed, so nothing older counts.
# A run that an account canceled isn't asked, since GitHub lists it among
# all those that a newer push replaced: a check that passed in one is said
# to have last passed earlier, with more commits since than there were.
class Suspects
  # A commit, as a person reads it: its short SHA and its subject.
  Commit = Data.define(:sha, :subject)

  # The conclusions of the runs whose passes count.
  CONCLUSIONS = %w[success failure].freeze

  # How many of the newest runs of each conclusion are asked for.
  ASKED = 50

  # The name of an artifact that records a pass (PassedSteps.marker), which
  # ends with the digest of what the check read (StepInputs#digest).
  MARKER = /\Apassed-(?<check>.+)-\h{24}\z/

  # +git+ answers git's output for its arguments, and raises when git
  # fails; +github+ is a GitHubAPI for the repository; +inputs+ is a
  # StepInputs, and +released+ the commit of the last release
  # (PlanBase#released).
  def initialize(git:, github:, inputs:, released:)
    @git = git
    @github = github
    @inputs = inputs
    @released = released
  end

  # The commits that could have broken +check+, newest first.
  def of(check) = log(passes.fetch(check, @released), @inputs.pathspecs(check))

  # Every commit since +commit+, newest first.
  def since(commit) = log(commit, [])

  private def log(since, paths)
    history
    @git.call("log", "--format=%h %s", "#{since}..HEAD", "--", *paths).lines(chomp: true).map { |line| Commit.new(*line.split(" ", 2)) }
  end

  # The commits since the last release, which the plan's checkout holds too
  # few of, fetched from origin with their count as GitHub gives it.
  private def history
    @history ||= begin
      head = @git.call("rev-parse", "HEAD").strip
      count = @github.get("compare/#{@released}...#{head}", per_page: 1, page: 2).fetch("ahead_by")
      @git.call("fetch", "-q", "--depth=#{count + 1}", "origin", head)
      @git.call("rev-list", "#{@released}..HEAD").lines(chomp: true)
    end
  end

  # The commit of the newest run in which each check passed, by the check.
  private def passes
    @passes ||= runs.each_with_object({}) do |run, found|
      @github.all("actions/runs/#{run.fetch('id')}/artifacts", "artifacts").each do |artifact|
        check = artifact.fetch("name")[MARKER, :check]
        found[check] ||= run.fetch("head_sha") if check
      end
    end
  end

  # Trunk's finished runs of the commits since the last release, those of
  # the newest commits first.
  private def runs
    CONCLUSIONS.flat_map { |status| @github.get("actions/workflows/ci.yml/runs", branch: PassedSteps::TRUNK, status:, per_page: ASKED).fetch("workflow_runs") }
      .select { |run| run.fetch("event") != "pull_request" && history.include?(run.fetch("head_sha")) }
      .sort_by { |run| history.index(run.fetch("head_sha")) }
  end
end
