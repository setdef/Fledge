# frozen_string_literal: true

require "open3"
require_relative "github_api"
require_relative "suspects/job_passes"

# The commits that could have broken a check: those since the commit it
# last passed at that touch a file it reads (StepInputs#pathspecs). A run
# of trunk covers every commit since the last one that passed, or since the
# check last passed in a red run, so a red run's commit is only the newest
# of those that may be at fault.
#
# The plan of ci.yml lists them for each check it plans
# (Suspects::RecordedPasses, Suspects::Report). In a workflow whose jobs
# each do one check, a step of a job that failed lists them for that job:
#
#   ruby tasks/suspects.rb WORKFLOW JOB
#
# finds the newest run of WORKFLOW, such as fast.yml, for a commit of trunk
# before this one in which the job named JOB passed, and prints every
# commit since, on standard output and in the job's summary
# (GITHUB_STEP_SUMMARY): such a job lints or runs the unit tests, which read
# the whole repository, its pages and workflows too. It reads
# GITHUB_REPOSITORY, GITHUB_API_URL, and GH_TOKEN.
class Suspects
  # A commit, as a person reads it: its short SHA and its subject.
  Commit = Data.define(:sha, :subject) do
    # The commit as an item of a Markdown list. Its subject is text that
    # anyone may have written, so none of it is read as Markdown or HTML.
    def to_s = "- `#{sha}` #{subject.gsub(/[\\`*_\[\]|~&<>]/) { |mark| "\\#{mark}" }}"
  end

  # +git+ answers git's output for its arguments, and raises when git
  # fails; +github+ is a GitHubAPI for the repository.
  def initialize(git:, github:)
    @git = git
    @github = github
    @shas = {}
    @depth = 0
  end

  # The commits since +commit+, an earlier commit of HEAD's history, newest
  # first; with +paths+, git's pathspecs, those that touch a file of theirs.
  def since(commit, paths = [])
    shas(commit)
    @git.call("log", "--format=%h %s", "#{commit}..HEAD", "--", *paths).lines(chomp: true).map { |line| Commit.new(*line.split(" ", 2)) }
  end

  # The SHAs of the commits since +commit+, newest first.
  def shas(commit)
    @shas[commit] ||= begin
      head = @git.call("rev-parse", "HEAD").strip
      deepen(head, @github.get("compare/#{commit}...#{head}", per_page: 1, page: 2).fetch("ahead_by") + 1)
      @git.call("rev-list", "#{commit}..HEAD").lines(chomp: true)
    end
  end

  # Fetches from origin the +depth+ newest commits up to +head+, since a
  # run's checkout holds too few. A fetch of fewer than the last one would
  # cut the history short again.
  private def deepen(head, depth)
    return if depth <= @depth

    @git.call("fetch", "-q", "--depth=#{depth}", "origin", head)
    @depth = depth
  end
end

if $PROGRAM_NAME == __FILE__
  abort "usage: ruby tasks/suspects.rb WORKFLOW JOB" unless ARGV.size == 2
  workflow, job = ARGV
  git = lambda do |*arguments|
    out, error, status = Open3.capture3("git", *arguments)
    raise "git #{arguments.join(' ')} failed: #{error}" unless status.success?

    out
  end
  github = GitHubAPI.new(repository: ENV.fetch("GITHUB_REPOSITORY"), token: ENV.fetch("GH_TOKEN"), api: ENV.fetch("GITHUB_API_URL", "https://api.github.com"))
  passed = Suspects::JobPasses.new(github:, workflow:, head: git.call("rev-parse", "HEAD").strip).commit_for(job)
  text = "None of the newest runs of #{workflow} for a commit before this one passed #{job}."
  if passed
    text = ["### The commits that could have broken #{job}", "", "It last passed at #{passed}.", "", *Suspects.new(git:, github:).since(passed)].join("\n")
  end
  puts text
  File.write(ENV.fetch("GITHUB_STEP_SUMMARY"), "#{text}\n", mode: "a") if ENV["GITHUB_STEP_SUMMARY"]
end
