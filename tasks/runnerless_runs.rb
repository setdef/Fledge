# frozen_string_literal: true

require_relative "github_api"
require_relative "passed_steps"

# Runs again the failed jobs of a run on trunk that is red only because
# GitHub never gave a job a runner.
#
# GitHub's hosted runners run out now and then, macOS arm64's most of
# all. A job that waits too long is cancelled with no runner, no steps,
# no log, and the annotation "The job was not acquired by Runner of
# type hosted even after multiple attempts". The jobs that need it are
# skipped, and the run is red until a person runs its failed jobs
# again, though nothing in it failed. A job of another leg that waits
# for what that job uploads fails as soon as it has ended without it
# (PassedSteps#wait), and is red for that alone, and with fail-fast on,
# GitHub then cancels the legs still running. A release waits on the
# run too, since Cutter releases only from a run that passed.
#
# This class tells such a run apart from every other red run, and asks
# GitHub to run its failed jobs again, as <tt>gh run rerun --failed</tt>
# does. A job that fail-fast cancelled doesn't count among the red jobs,
# since the leg that failed is red itself. It never asks for a run in
# which any job but those three kinds ran a step and failed, or was
# cancelled for another reason, so a real failure stays exactly as red
# as it is, nor for any run but trunk's own, whoever asks. Nor does it
# ask while a newer run of the workflow goes or waits that checks what
# the run would, since the two would compete for the runner that was
# missing.
# .github/workflows/runnerless.yml calls it when a run of CI, Fast, Unit, or
# ruby/spec on trunk ends red.
#
#   ruby tasks/runnerless_runs.rb RUN ATTEMPT [--dry-run] [--exit-status]
#
# prints what it did, or with --dry-run what it would do, and why. With
# --exit-status it exits 3 when it left the run, so that a script can
# tell; it exits 0 otherwise, and 1 when GitHub's API fails. It reads GITHUB_REPOSITORY, GITHUB_API_URL, and GH_TOKEN or GITHUB_TOKEN,
# as a workflow's steps have them.
class RunnerlessRuns
  # What to do with a run, and why: +action+ is :rerun or :leave.
  class Verdict < Data.define(:action, :reason); end

  # The only branch whose runs are run again. On any other, a run queued
  # again would cancel the newer run in progress there, and so would a
  # pull request's run, whose head branch may be a fork's trunk.
  BRANCH = "trunk"

  # How the message of a release's commit starts. Its run of ci.yml checks
  # everything since the last release, more than a later commit's does.
  RELEASE = "chore: release "

  # The workflows .github/workflows/runnerless.yml follows, by their files'
  # paths.
  FOLLOWED = %r{\A\.github/workflows/(?:ci|fast|ruby-spec|unit-[\w-]+)\.yml\z}

  # Items asked for on each page of the API's answers.
  PER_PAGE = GitHubAPI::PER_PAGE

  # The annotation GitHub gives a job it cancelled because no runner
  # took it.
  NOT_ACQUIRED = "The job was not acquired by Runner of type hosted"

  # How the annotation begins that GitHub gives a job it cancelled
  # because another leg of its matrix failed (strategy.fail-fast). It
  # goes on to name that leg's matrix key.
  FAIL_FAST = 'The strategy configuration was canceled because "'

  # The attempts a run may have before it is left for a person: this
  # class runs a run's failed jobs again at most twice.
  ATTEMPTS = 3

  # Jobs whose conclusion makes a run red.
  PASSED = %w[success skipped neutral].freeze

  # +pause+ is the seconds to wait before repeating a request GitHub
  # failed on its side. With +dry_run+, nothing is asked of GitHub but
  # reads.
  def initialize(repository:, token:, api: "https://api.github.com", pause: 5, dry_run: false)
    @github = GitHubAPI.new(repository:, token:, api:, pause:)
    @dry_run = dry_run
  end

  # Decides what to do with attempt +attempt+ of run +id+, runs its failed
  # jobs again when each of them never got a runner or waited for one that
  # did not, and returns the Verdict.
  def call(id, attempt)
    verdict = judge(@github.get("actions/runs/#{id}"), attempt)
    @github.post("actions/runs/#{id}/rerun-failed-jobs") if verdict.action == :rerun && !@dry_run
    verdict
  end

  private def judge(run, attempt)
    branch, event = run.values_at("head_branch", "event")
    return leave("it is a #{event} run of #{branch}, not one of #{BRANCH}'s own") unless trunks?(run)

    latest = run.fetch("run_attempt")
    return leave("it is on attempt #{latest} now, not #{attempt}") unless latest == attempt
    return leave("it has had #{attempt} attempts, as many as this runs") if attempt >= ATTEMPTS
    return leave("it is #{run['status']}, #{run['conclusion'].inspect}, not a completed failure") unless run.values_at("status", "conclusion") == %w[completed failure]

    red = @github.all("actions/runs/#{run.fetch('id')}/attempts/#{attempt}/jobs", "jobs").reject { |job| PASSED.include?(job["conclusion"]) }
    return leave("it has no red job") if red.empty?

    fail_fast, red = red.partition { |job| fail_fast?(job) }
    return leave("fail-fast cancelled #{names(fail_fast)}, and no other job is red") if red.empty?

    runnerless, others = red.partition { |job| runnerless?(job) }
    waiters, real = others.partition { |job| waited_for?(job, runnerless) }
    return leave("#{names(real)} ran or was cancelled for another reason") unless real.empty?

    return leave("this does not know what its workflow, #{run.fetch('path')}, checks") unless FOLLOWED.match?(run.fetch("path"))

    newer = covering(run)
    return leave("newer run #{newer.join(', ')} goes or waits, which checks what it would") unless newer.empty?

    Verdict.new(action: :rerun, reason: rerun_reason(runnerless, waiters, fail_fast))
  end

  private def rerun_reason(runnerless, waiters, fail_fast)
    reason = "#{names(runnerless)} never got a runner"
    reason = "#{reason}, and #{names(waiters)} waited for it" unless waiters.empty?
    fail_fast.empty? ? reason : "#{reason}; fail-fast cancelled #{names(fail_fast)}"
  end

  private def trunks?(run)
    run["head_branch"] == BRANCH && run["event"] != "pull_request"
  end

  # The IDs of the newer runs of +run+'s workflow on trunk that have not
  # ended and check what +run+ would. A later commit's run checks what an
  # earlier one's does, but for a run of fast.yml, whose lint is its
  # commit's only verdict, and a release commit's run, which only another
  # run of its commit stands in for. GitHub lists a workflow's runs newest
  # first, so the unended ones are on the first page.
  private def covering(run)
    listed = @github.get("actions/workflows/#{run.fetch('workflow_id')}/runs", branch: BRANCH, per_page: PER_PAGE, page: 1)
    newer = listed.fetch("workflow_runs").select do |other|
      other.fetch("id") > run.fetch("id") && other["status"] != "completed" && other["event"] != "pull_request"
    end
    newer = newer.select { |other| other["head_sha"] == run.fetch("head_sha") } if own_checks?(run)
    newer.map { |other| other.fetch("id") }
  end

  # Whether +run+ checks what no run of another commit does.
  private def own_checks?(run)
    case run.fetch("path")
    when ".github/workflows/fast.yml" then true
    when ".github/workflows/ci.yml" then run.dig("head_commit", "message").to_s.start_with?(RELEASE)
    else false
    end
  end

  # A job GitHub cancelled before any runner took it: no runner, no
  # steps, and GitHub's annotation saying so. An annotation's message may
  # be null in GitHub's schema, and then says nothing.
  private def runnerless?(job)
    return false unless job["conclusion"] == "cancelled" && job.fetch("steps").empty? && job["runner_name"].to_s.empty?

    annotated?(job, NOT_ACQUIRED)
  end

  # A job GitHub cancelled because another leg of its matrix failed. It
  # ran steps on a runner, and the leg that failed is red itself, so this
  # job adds nothing to the run's causes.
  private def fail_fast?(job)
    job["conclusion"] == "cancelled" && annotated?(job, FAIL_FAST)
  end

  # A job that failed because a job it waits for (PassedSteps#wait) ended
  # without its artifact, and that job is one of +runnerless+: the
  # failure's message says which job it is. It is red only because that
  # job got no runner, so running it again with that job loses nothing.
  private def waited_for?(job, runnerless)
    return false if runnerless.empty?

    annotated?(job, *runnerless.map { |each| PassedSteps.ended_prefix(each.fetch("name")) })
  end

  # Whether a message of +job+'s annotations begins with any of +prefixes+.
  private def annotated?(job, *prefixes)
    annotations = @github.get("check-runs/#{job.fetch('id')}/annotations", per_page: PER_PAGE, page: 1)
    annotations.any? { |annotation| annotation["message"].to_s.start_with?(*prefixes) }
  end

  private def names(jobs)
    jobs.map { |job| job.fetch("name") }.join(", ")
  end

  private def leave(reason)
    Verdict.new(action: :leave, reason:)
  end
end

if $PROGRAM_NAME == __FILE__
  dry_run = ARGV.delete("--dry-run")
  exit_status = ARGV.delete("--exit-status")
  id, attempt = ARGV
  abort "usage: ruby tasks/runnerless_runs.rb RUN ATTEMPT [--dry-run] [--exit-status]" unless id && attempt
  token = ENV["GH_TOKEN"] || ENV.fetch("GITHUB_TOKEN")
  api = ENV.fetch("GITHUB_API_URL", "https://api.github.com")
  runs = RunnerlessRuns.new(repository: ENV.fetch("GITHUB_REPOSITORY"), token:, api:, dry_run: !dry_run.nil?)
  begin
    verdict = runs.call(Integer(id), Integer(attempt))
    done = { rerun: dry_run ? "Would run its failed jobs again" : "Ran its failed jobs again", leave: "Left it as it is" }.fetch(verdict.action)
    puts "Run #{id}, attempt #{attempt}: #{done}: #{verdict.reason}."
    exit 3 if exit_status && verdict.action == :leave
  rescue GitHubAPI::Error => e
    abort "#{'::error::' if ENV['GITHUB_ACTIONS']}#{e.message}"
  end
end
