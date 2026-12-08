# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/loopback_server"
require_relative "../tasks/ci_runs"
require "json"

# How release.yml and cut.yml learn that a commit passed CI
# without running CI again: GitHub's REST API, served
# here by a loopback server that answers as GitHub's does, read through
# Net::HTTP itself.
class CIRunsTest < Minitest::Test
  SHA = "0123456789abcdef0123456789abcdef01234567"

  def test_finds_the_run_whose_every_job_passed
    with_api(runs: [a_run(7)], jobs: { 7 => [a_job("Check (x86_64 Linux)"), a_job("Check (arm64 macOS)")] }) do |server, runs|
      assert_equal 7, runs.green(SHA)
      assert_equal ["Bearer secret"], server.authorizations.uniq
    end
  end

  # A pin-only commit's CI skips the jobs a pin cannot change, so
  # a skipped job counts unless every job has to have run.
  def test_skipped_jobs_count_only_when_every_job_need_not_have_run
    with_api(runs: [a_run(7)], jobs: { 7 => [a_job("Check (x86_64 Linux)"), a_job("Check (arm64 macOS)", "skipped")] }) do |_, runs|
      assert_equal 7, runs.green(SHA)

      error = assert_raises(CIRuns::NotGreen) { runs.green(SHA, skipped: false) }
      assert_includes error.message, "Check (arm64 macOS): skipped"
    end
  end

  def test_neutral_and_skipped_jobs_pass_and_a_failed_cancelled_or_timed_out_one_does_not
    with_api(runs: [a_run(7)], jobs: { 7 => [a_job("Check (x86_64 Linux)"), a_job("Licensing page is current", "neutral"), a_job("Check (arm64 macOS)", "skipped")] }) do |_, runs|
      assert_equal 7, runs.green(SHA)
    end
    %w[cancelled timed_out failure].each do |conclusion|
      with_api(runs: [a_run(7)], jobs: { 7 => [a_job("Check (x86_64 Linux)"), a_job("Check (arm64 macOS)", "skipped"), a_job("Check (x64 Windows)", conclusion)] }) do |_, runs|
        assert_includes assert_raises(CIRuns::NotGreen) { runs.green(SHA) }.message, "Check (x64 Windows): #{conclusion}"
      end
    end
  end

  def test_refuses_a_run_with_a_failed_job_and_names_the_run_and_the_job
    with_api(runs: [a_run(7)], jobs: { 7 => [a_job("Check (x86_64 Linux)"), a_job("Check (aarch64 Linux)", "failure")] }) do |_, runs|
      error = assert_raises(CIRuns::NotGreen) { runs.green(SHA) }
      assert_includes error.message, "https://github.com/setdef/Fledge/actions/runs/7"
      assert_includes error.message, "Check (aarch64 Linux): failure"
      refute_includes error.message, "Check (x86_64 Linux)"
      refute_kind_of CIRuns::Unfinished, error
    end
  end

  def test_refuses_a_run_that_has_not_finished
    with_api(runs: [a_run(7, status: "in_progress", conclusion: nil)], jobs: { 7 => [a_job("Check (x86_64 Linux)", nil, status: "in_progress")] }) do |_, runs|
      error = assert_raises(CIRuns::Unfinished) { runs.green(SHA) }
      assert_includes error.message, "actions/runs/7"
      assert_includes error.message, "in_progress"
    end
  end

  # A commit inside a batch has no run of its own, so the
  # message says how a commit gets one.
  def test_refuses_a_commit_with_no_run_of_its_own
    with_api(runs: [], jobs: {}) do |_, runs|
      error = assert_raises(CIRuns::NotGreen) { runs.green(SHA) }
      assert_includes error.message, SHA
      assert_includes error.message, "no run of ci.yml on a push or a dispatch"
      assert_includes error.message, "push it alone, as the head of its push"
    end
  end

  # A run started by hand or by a workflow (workflow_dispatch) checks
  # out the very commit, on whatever branch it was started, as a push's
  # run does, and runs the same jobs, so it is the commit's run as a push's is.
  def test_takes_a_dispatched_run_on_any_branch
    with_api(runs: [a_run(7, event: "workflow_dispatch", branch: "release-next")], jobs: { 7 => [a_job("Check (x86_64 Linux)")] }) do |_, runs|
      assert_equal 7, runs.green(SHA)
    end
  end

  # A pull request's run checks out a merge of the commit with its base,
  # not the commit, so its verdict is not the commit's, green or not.
  def test_leaves_a_pull_requests_run
    listed = [a_run(9, event: "pull_request", branch: "feature"), a_run(8, branch: "feature", conclusion: "failure")]
    with_api(runs: listed, jobs: { 9 => [a_job("Check (x86_64 Linux)")], 8 => [a_job("Check (x86_64 Linux)", "failure")] }) do |_, runs|
      assert_includes assert_raises(CIRuns::NotGreen) { runs.green(SHA) }.message, "actions/runs/8"
    end
    with_api(runs: [a_run(9, event: "pull_request")], jobs: { 9 => [a_job("Check (x86_64 Linux)")] }) do |_, runs|
      assert_includes assert_raises(CIRuns::NotGreen) { runs.green(SHA) }.message, "no run of ci.yml on a push or a dispatch"
    end
  end

  # A run whose failed jobs were run again is green when their latest
  # attempts passed: GitHub's filter=latest gives each job's newest
  # attempt, which is the only answer the server here gives.
  def test_takes_each_jobs_latest_attempt_in_a_run_that_was_run_again
    with_api(runs: [a_run(7, attempt: 2)], jobs: { 7 => [a_job("Check (x86_64 Linux)"), a_job("Check (x64 Windows)")] }) do |_, runs|
      assert_equal 7, runs.green(SHA)
    end
  end

  # Runs come newest first. A commit is tested once any of its runs is
  # green; of two green runs, the newest one's runtimes are the pinned
  # ones, as release.yml picks it.
  def test_takes_the_newest_green_run_of_several
    jobs = { 9 => [a_job("Check (x86_64 Linux)", "cancelled")], 8 => [a_job("Check (x86_64 Linux)")], 7 => [a_job("Check (x86_64 Linux)")] }
    with_api(runs: [a_run(9, conclusion: "cancelled"), a_run(8), a_run(7)], jobs:) do |_, runs|
      assert_equal 8, runs.green(SHA)
    end
  end

  def test_reads_every_page_of_a_runs_jobs
    jobs = Array.new(CIRuns::PER_PAGE) { |index| a_job("Check (#{index})") } + [a_job("Check (ARM64 Windows)", "failure")]
    with_api(runs: [a_run(7)], jobs: { 7 => jobs }) do |_, runs|
      error = assert_raises(CIRuns::NotGreen) { runs.green(SHA) }
      assert_includes error.message, "Check (ARM64 Windows): failure"
    end
  end

  # A tag Cutter's release job makes in a run of ci.yml starts release.yml
  # while that run is still going: the run's own release job is what
  # publishes the release, so the commit's run is the one release.yml
  # leaves it to.
  def test_names_the_run_that_has_not_finished_when_none_is_green
    with_api(runs: [a_run(7, status: "in_progress", conclusion: nil)], jobs: { 7 => [a_job("Check (x86_64 Linux)", nil, status: "in_progress")] }) do |_, runs|
      assert_equal 7, runs.pending(SHA)
    end
  end

  def test_names_no_run_when_the_commit_has_none
    with_api(runs: [], jobs: {}) do |_, runs|
      assert_nil runs.pending(SHA)
    end
  end

  # A run started again, or by hand, beside a run that passed leaves the
  # commit released by hand as it was: the green run is what release.yml
  # publishes.
  def test_names_no_run_when_one_is_green_beside_one_that_has_not_finished
    with_api(runs: [a_run(9, status: "queued", conclusion: nil), a_run(7)], jobs: { 7 => [a_job("Check (x86_64 Linux)")] }) do |_, runs|
      assert_nil runs.pending(SHA)
    end
  end

  # release.yml takes only a run in which every job passed, so a skipped
  # job doesn't make a run the green one.
  def test_a_run_with_a_skipped_job_is_not_green_for_the_release
    jobs = { 7 => [a_job("Check (x86_64 Linux)"), a_job("Install the release", "skipped")] }
    with_api(runs: [a_run(9, status: "in_progress", conclusion: nil), a_run(7)], jobs:) do |_, runs|
      assert_equal 9, runs.pending(SHA)
    end
  end

  def test_names_no_run_when_every_run_has_finished_and_none_is_green
    with_api(runs: [a_run(7, conclusion: "failure")], jobs: { 7 => [a_job("Check (x86_64 Linux)", "failure")] }) do |_, runs|
      assert_nil runs.pending(SHA)
    end
  end

  def test_says_what_the_api_answered_when_it_refuses
    server = LoopbackServer.new
    runs = CIRuns.new(repository: "setdef/Fledge", token: "secret", api: server.url(""), pause: 0)
    error = assert_raises(CIRuns::Error) { runs.green(SHA) }
    assert_includes error.message, "404"
    assert_equal 1, server.requests.size
  ensure
    server&.stop
  end

  # GitHub's API answers 502 now and then; on 2026-11-03 it did for
  # every jobs request of run 41596806895 at 100 a page, and not at 50.
  def test_asks_again_when_the_api_fails_on_its_side
    answers = [[502, {}, '{"message": "Server Error"}'], [200, {}, JSON.generate(total_count: 1, workflow_runs: [a_run(7)])]]
    server = LoopbackServer.new(runs_path => -> { (answers.size > 1) ? answers.shift : answers.first }, jobs_path(7, 1) => [200, {}, JSON.generate(total_count: 1, jobs: [a_job("Check (x86_64 Linux)")])])
    runs = CIRuns.new(repository: "setdef/Fledge", token: "secret", api: server.url(""), pause: 0)
    assert_equal 7, runs.green(SHA)
  ensure
    server&.stop
  end

  def test_gives_up_when_the_api_keeps_failing_on_its_side
    server = LoopbackServer.new(runs_path => [503, {}, "unavailable"])
    runs = CIRuns.new(repository: "setdef/Fledge", token: "secret", api: server.url(""), pause: 0)
    error = assert_raises(CIRuns::Error) { runs.green(SHA) }
    assert_includes error.message, "503"
    assert_equal CIRuns::ATTEMPTS, server.requests.size
  ensure
    server&.stop
  end

  private def with_api(runs:, jobs:)
    routes = { runs_path => [200, {}, JSON.generate(total_count: runs.size, workflow_runs: runs)] }
    jobs.each do |id, list|
      list.each_slice(CIRuns::PER_PAGE).with_index(1) do |page, number|
        routes[jobs_path(id, number)] = [200, {}, JSON.generate(total_count: list.size, jobs: page)]
      end
    end
    server = LoopbackServer.new(routes)
    yield server, CIRuns.new(repository: "setdef/Fledge", token: "secret", api: server.url(""), pause: 0)
  ensure
    server&.stop
  end

  private def runs_path
    "/repos/setdef/Fledge/actions/workflows/ci.yml/runs?head_sha=#{SHA}&per_page=#{CIRuns::PER_PAGE}&page=1"
  end

  private def jobs_path(id, page)
    "/repos/setdef/Fledge/actions/runs/#{id}/jobs?filter=latest&per_page=#{CIRuns::PER_PAGE}&page=#{page}"
  end

  private def a_run(id, status: "completed", conclusion: "success", attempt: 1, event: "push", branch: "trunk")
    { id:, html_url: "https://github.com/setdef/Fledge/actions/runs/#{id}", head_sha: SHA, head_branch: branch, event:, status:, conclusion:, run_attempt: attempt }
  end

  private def a_job(name, conclusion = "success", status: "completed")
    { name:, status:, conclusion: }
  end
end
