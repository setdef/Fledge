# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

# Finds a commit's green run of ci.yml, on a push or a dispatch, from
# GitHub's REST API.
#
# A release tags a commit only once CI has passed on it, and publishes the
# runtimes CI built from that commit's parent. Running all of CI again on the
# tag proves nothing the push already proved, takes half an hour, and draws
# every flaky mirror and runner a second time; 0.2.0 was never published because
# that second run failed on a download unrelated to its runtimes.
#
# This class looks the commit's run up instead: a run of a push of it,
# or one started on a branch whose head it was (workflow_dispatch), as
# cut.yml and the build cop start them, since both check out the very commit and
# ci.yml chooses its jobs from the commit alone; never a pull request's,
# which checks out a merge of it. A run counts when it has
# finished and the latest attempt of every one of its jobs passed, or,
# where allowed, was skipped or neutral, so a run whose failed jobs were run again
# counts once they pass. release.yml and cut.yml ask it for the run whose
# files a release publishes, in which every job passed, so both take the
# same one.
#
# A tag that Cutter's release job makes starts release.yml while the run
# that made it is still going, and that run's release job publishes the
# release, so release.yml first asks which run of the commit has not
# finished.
#
#   ruby tasks/ci_runs.rb green COMMIT [--every-job]
#   ruby tasks/ci_runs.rb pending COMMIT
#
# green prints the run's ID, or fails saying which run is not green and why.
# pending prints the ID of the run that has not finished, and nothing when
# there is none. Both read GITHUB_REPOSITORY, GITHUB_API_URL, and GH_TOKEN
# or GITHUB_TOKEN, as a workflow's steps have them.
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

  # The ID of the newest run of ci.yml on a push or a dispatch of +commit+
  # that has not finished, or nil when one of its runs finished with every
  # job a success, or every run has finished.
  def pending(commit)
    runs = runs_of(commit)
    return if runs.any? { |run| problems(run, skipped: false).empty? }

    runs.find { |run| run.fetch("status") != "completed" }&.fetch("id")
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
      failed = jobs.reject { |job| job.fetch("status") == "completed" && passed?(job, skipped:) }
      list = failed.map { |job| "#{job.fetch('name')}: #{job['conclusion'] || job.fetch('status')}" }
      list << "the run's conclusion is #{run['conclusion']}" if list.empty? && run["conclusion"] != "success"
      list << "the run has no jobs" if jobs.empty?
      list
    else
      ["the run is #{run.fetch('status')}; wait for it to finish, then try again"]
    end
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
  command, commit = ARGV.shift(2)
  abort "usage: ruby tasks/ci_runs.rb green COMMIT [--every-job] | pending COMMIT" unless %w[green pending].include?(command) && commit
  every = ARGV.delete("--every-job")
  token = ENV["GH_TOKEN"] || ENV.fetch("GITHUB_TOKEN")
  runs = CIRuns.new(repository: ENV.fetch("GITHUB_REPOSITORY"), token:, api: ENV.fetch("GITHUB_API_URL", "https://api.github.com"))
  begin
    if command == "pending"
      pending = runs.pending(commit)
      puts pending if pending
    else
      puts runs.green(commit, skipped: !every)
    end
  rescue CIRuns::Error => e
    abort "#{'::error::' if ENV['GITHUB_ACTIONS']}#{e.message}"
  end
end
