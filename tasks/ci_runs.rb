# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

# Finds a commit's green run of ci.yml, on a push or a dispatch, from
# GitHub's REST API.
#
# ruby-spec.yml takes the runtimes of trunk's newest commit with a green
# run, and tasks/version_commit.rb asks whether the run of a version
# commit's parent passed every job.
#
# A commit's run is a run of a push of it, or one started on a branch
# whose head it was (workflow_dispatch), as the build cop starts them,
# since both check out the very commit and ci.yml chooses its jobs from
# the commit alone; never a pull request's, which checks out a merge of
# it. A run counts when it has finished and the latest attempt of every
# one of its jobs passed, or, where allowed, was skipped or neutral, so a
# run whose failed jobs were run again counts once they pass. The jobs of
# UNCOUNTED are left out of that, and a skipped one of PUBLISHING is too.
#
#   ruby tasks/ci_runs.rb green COMMIT
#
# prints the run's ID, or fails saying which run is not green and why. It
# reads GITHUB_REPOSITORY, GITHUB_API_URL, and GH_TOKEN or GITHUB_TOKEN,
# as a workflow's steps have them.
class CIRuns
  # GitHub's API answered something other than success.
  class Error < StandardError; end

  # The commit has no run of the workflow that is green.
  class NotGreen < Error; end

  # The newest run has not finished, so it may yet be green.
  class Unfinished < NotGreen; end

  # The workflow whose runs count.
  WORKFLOW = "ci.yml"

  # Items asked for on each page. GitHub allows 100, but on 2026-11-03
  # it answered 502 to every request for 100 of the jobs of a run that
  # had been run again (41596806895), and answered 50 at once.
  PER_PAGE = 50

  # The events whose runs check out the commit itself.
  EVENTS = %w[push workflow_dispatch].freeze

  # Why a pushed commit can have no run, and how to give it one. A run
  # of ci.yml on trunk covers every commit pushed since the run before it
  # started, and only its head has a run of its own.
  NO_RUN = "a commit pushed with others after it, or whose waiting run a newer push replaced, " \
    "has none of its own; push it alone, as the head of its push, and wait for CI to pass"

  # The conclusions of a job that let its run count. GitHub's job
  # conclusions are success, failure, neutral, cancelled, skipped,
  # timed_out, action_required, and stale. A skipped job did not fail:
  # its own +if:+ chose not to run it, and a run is red only for a job
  # that went wrong. A
  # neutral one did not fail either, and tasks/runnerless_runs.rb counts
  # it the same way. A failed, cancelled, timed-out, or stale job, or one
  # that wants a person's action, keeps a run from counting.
  PASSED = %w[success skipped neutral].freeze

  # The jobs that publish and prove nothing, whatever becomes of them:
  # ci.yml's job that starts the documentation site is skipped in a run
  # that released nothing, and its failure leaves the run green.
  UNCOUNTED = ["Documentation site"].freeze

  # The other jobs of ci.yml after the release, which publish what it
  # released. One skipped, as in a run that released nothing, keeps no run
  # from counting, and one that ran counts as any job does. GitHub lists a
  # skipped job that calls a workflow by its own name alone, and one that
  # ran with the called job's name after it, as homebrew / homebrew.
  PUBLISHING = %w[homebrew scoop winget rubygems].freeze

  # How many times a request is made when GitHub fails on its side (5xx).
  ATTEMPTS = 4

  # +pause+ is the seconds to wait before the first repeat of a request
  # GitHub failed on its side, doubled for each repeat after it.
  def initialize(repository:, token:, api: "https://api.github.com", pause: 5)
    @repository = repository
    @token = token
    @api = api.delete_suffix("/")
    @pause = pause
    @problems = {}
  end

  # The ID of the newest run of ci.yml on a push or a dispatch of
  # +commit+, on any branch, that finished with every job's latest attempt a success, or
  # with +skipped+, a success or skipped. Raises NotGreen naming the
  # newest run and what is wrong with it when no run is green.
  def green(commit, skipped: true)
    runs = runs_of(commit)
    raise NotGreen, "#{commit} has no run of #{WORKFLOW} on a push or a dispatch: #{NO_RUN}" if runs.empty?

    found = runs.find { |run| problems(run, skipped:).empty? }
    return found.fetch("id") if found

    newest = runs.first
    error = (newest.fetch("status") == "completed") ? NotGreen : Unfinished
    raise error, "CI run #{newest.fetch('html_url')} of #{commit} is not green: #{problems(newest, skipped:).join('; ')}"
  end

  # The runs of ci.yml on a push or a dispatch of +commit+, newest first.
  private def runs_of(commit)
    runs = all("actions/workflows/#{WORKFLOW}/runs", "workflow_runs", head_sha: commit)
    runs.select { |run| EVENTS.include?(run.fetch("event")) }.sort_by { |run| -run.fetch("id") }
  end

  # What keeps +run+ from counting: that it has not finished, and each
  # job whose latest attempt neither passed nor, with +skipped+, was
  # skipped.
  private def problems(run, skipped:)
    @problems[[run.fetch("id"), skipped]] ||= if run.fetch("status") == "completed"
      jobs = all("actions/runs/#{run.fetch('id')}/jobs", "jobs", filter: "latest")
      failed = jobs.reject { |job| uncounted?(job) || (job.fetch("status") == "completed" && passed?(job, skipped:)) }
      list = failed.map { |job| "#{job.fetch('name')}: #{job['conclusion'] || job.fetch('status')}" }
      list << "the run's conclusion is #{run['conclusion']}" if list.empty? && run["conclusion"] != "success"
      list << "the run has no jobs" if jobs.empty?
      list
    else
      ["the run is #{run.fetch('status')}; wait for it to finish, then try again"]
    end
  end

  # Whether +job+ says nothing of the commit: one of UNCOUNTED, or one of
  # PUBLISHING that was skipped.
  private def uncounted?(job)
    name = job.fetch("name")
    UNCOUNTED.include?(name) || (PUBLISHING.include?(name) && job["conclusion"] == "skipped")
  end

  # Whether +job+ passed: with +skipped+, as PASSED says; without, only
  # a success.
  private def passed?(job, skipped:)
    return PASSED.include?(job["conclusion"]) if skipped

    job["conclusion"] == "success"
  end

  # Every item under +key+ on every page of the API's answer at +path+.
  private def all(path, key, **query)
    items = []
    (1..).each do |page|
      answer = get(path, **query, per_page: PER_PAGE, page:)
      batch = answer.fetch(key)
      items.concat(batch)
      return items if batch.size < PER_PAGE || items.size >= answer.fetch("total_count")
    end
    items
  end

  # The API's answer at +path+, asked again after a pause while GitHub
  # fails on its side.
  private def get(path, **query)
    uri = URI("#{@api}/repos/#{@repository}/#{path}?#{URI.encode_www_form(query)}")
    response = nil
    ATTEMPTS.times do |attempt|
      sleep(@pause * (2 ** (attempt - 1))) if attempt.positive?
      response = request(uri)
      break unless response.is_a?(Net::HTTPServerError)
    end
    raise Error, "GitHub's API answered #{response.code} for #{uri}: #{response.body}" unless response.is_a?(Net::HTTPSuccess)

    JSON.parse(response.body)
  end

  private def request(uri)
    request = Net::HTTP::Get.new(uri)
    request["Accept"] = "application/vnd.github+json"
    request["Authorization"] = "Bearer #{@token}"
    request["X-GitHub-Api-Version"] = "2022-11-28"
    Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https") { |http| http.request(request) }
  end
end

if $PROGRAM_NAME == __FILE__
  command, commit = ARGV
  abort "usage: ruby tasks/ci_runs.rb green COMMIT" unless command == "green" && commit
  token = ENV["GH_TOKEN"] || ENV.fetch("GITHUB_TOKEN")
  runs = CIRuns.new(repository: ENV.fetch("GITHUB_REPOSITORY"), token:, api: ENV.fetch("GITHUB_API_URL", "https://api.github.com"))
  begin
    puts runs.green(commit)
  rescue CIRuns::Error => e
    abort "#{'::error::' if ENV['GITHUB_ACTIONS']}#{e.message}"
  end
end
