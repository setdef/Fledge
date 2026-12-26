# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/loopback_server"
require_relative "../tasks/runnerless_runs"
require_relative "../tasks/passed_steps"
require "json"
require "yaml"

# How a run on trunk that is red only because GitHub never gave one of
# its jobs a runner comes right on its own, and how every other red run
# stays as red as it is. Each case is GitHub's own answer for a real run of this
# repository, recorded in test/fixtures/runnerless with only the fields
# read here kept, and served by a loopback server at GitHub's paths.
class RunnerlessRunsTest < Minitest::Test
  FIXTURES = File.expand_path("fixtures/runnerless", __dir__)

  # The message of a commit that is no release's.
  ORDINARY = { "head_commit" => { "message" => "docs: say what 0.14.0 left open" } }.freeze

  # Run 49288449369's arm64 macOS leg never got a runner, and its x86_64
  # Linux leg, which waits for that leg's runtime, failed as soon as the
  # macOS leg had ended without it (PassedSteps#wait). Here the run is as
  # attempt 1 of it was before a person cancelled it, with the two legs'
  # ends as the wait now leaves them: the macOS leg's the recorded one.
  def test_runs_again_a_run_whose_red_jobs_are_a_job_no_runner_took_and_the_one_that_waited_for_it
    with_waiting_case do |server, runs|
      verdict = runs.call(49_288_449_369, 1)
      assert_equal :rerun, verdict.action
      assert_equal "Check (arm64 macOS) never got a runner, and Check (x86_64 Linux) waited for it", verdict.reason
      assert_equal ["POST /repos/setdef/Fledge/actions/runs/49288449369/rerun-failed-jobs"], posts(server)
    end
  end

  # A job that waited for a job that ran a step and failed is red for a
  # real failure beside it, and the run stays as it is.
  def test_leaves_a_run_whose_waited_for_job_ran_a_step
    with_waiting_case(macos: { "steps" => [{ "name" => "Set up job" }], "runner_name" => "GitHub Actions 1", "conclusion" => "failure" }) do |server, runs|
      verdict = runs.call(49_288_449_369, 1)
      assert_equal :leave, verdict.action
      assert_includes verdict.reason, "Check (x86_64 Linux), Check (arm64 macOS)"
      assert_empty posts(server)
    end
  end

  # A job that waited for a job no runner took, with a job beside it that
  # failed for itself, leaves the run as it is.
  def test_leaves_a_run_with_a_real_failure_beside_a_job_that_waited
    with_waiting_case(windows: { "conclusion" => "failure" }) do |server, runs|
      verdict = runs.call(49_288_449_369, 1)
      assert_equal :leave, verdict.action
      assert_equal "Check (x64 Windows) ran or was cancelled for another reason", verdict.reason
      assert_empty posts(server)
    end
  end

  # With fail-fast on, GitHub cancels the legs still running when the
  # waiting leg fails. Each of them ran steps on a runner, and its
  # annotation says which leg's failure cancelled it. The failed leg is
  # judged on its own, so the legs it cancelled add nothing: here run
  # 49288449369 with its x64 Windows leg cancelled that way.
  def test_runs_again_a_run_whose_legs_fail_fast_cancelled_beside_the_jobs_it_runs_again_for
    with_waiting_case(windows: { "conclusion" => "cancelled" }, annotations: { "151659096696" => fail_fast_annotations }) do |server, runs|
      verdict = runs.call(49_288_449_369, 1)
      assert_equal :rerun, verdict.action
      assert_equal "Check (arm64 macOS) never got a runner, and Check (x86_64 Linux) waited for it; fail-fast cancelled Check (x64 Windows)", verdict.reason
      assert_equal ["POST /repos/setdef/Fledge/actions/runs/49288449369/rerun-failed-jobs"], posts(server)
    end
  end

  # A leg that was cancelled for another reason, such as the run's
  # cancellation or its time limit, keeps the run as it is.
  def test_leaves_a_run_with_a_leg_cancelled_for_a_reason_other_than_fail_fast
    with_waiting_case(windows: { "conclusion" => "cancelled" }, annotations: { "151659096696" => [annotation("The operation was canceled.")] }) do |server, runs|
      verdict = runs.call(49_288_449_369, 1)
      assert_equal :leave, verdict.action
      assert_equal "Check (x64 Windows) ran or was cancelled for another reason", verdict.reason
      assert_empty posts(server)
    end
  end

  # A leg that failed for itself and the legs it cancelled, as in run
  # 49303627272, where the x64 Windows leg failed a step: the run stays
  # as it is, and only the leg that failed is named.
  def test_leaves_a_run_whose_failed_leg_fail_fast_cancelled_the_others
    with_case("49303627272-1") do |server, runs|
      verdict = runs.call(49_303_627_272, 1)
      assert_equal :leave, verdict.action
      assert_equal "Check (x64 Windows) ran or was cancelled for another reason", verdict.reason
      assert_empty posts(server)
    end
  end

  # Legs that fail-fast cancelled are no reason to run a run again when
  # the leg that cancelled them is not red: here run 49303627272 with
  # its x64 Windows leg as if it had passed.
  def test_leaves_a_run_whose_only_red_jobs_are_legs_fail_fast_cancelled
    with_case("49303627272-1", job: { 151_732_696_533 => { "conclusion" => "success" } }) do |server, runs|
      verdict = runs.call(49_303_627_272, 1)
      assert_equal :leave, verdict.action
      assert_includes verdict.reason, "fail-fast"
      assert_empty posts(server)
    end
  end

  # A job whose wait named a job that passed was not waiting for a job no
  # runner took, and a job that failed with the message of a wait that ran
  # out of time, as it did before the wait read the job it waits for, has
  # nothing to say of one.
  def test_leaves_a_job_whose_message_names_no_job_no_runner_took
    named_passed = "#{PassedSteps.ended_prefix('Check (x64 Windows)')} success, and run 49288449369 lists no runtime-x64-mingw-ucrt"
    timed_out = "no artifact runtime-arm64-darwin in run 49288449369 after 7200 seconds"
    [named_passed, timed_out, "Process completed with exit code 1."].each do |message|
      with_waiting_case(message:) do |server, runs|
        verdict = runs.call(49_288_449_369, 1)
        assert_equal :leave, verdict.action, message
        assert_equal "Check (x86_64 Linux) ran or was cancelled for another reason", verdict.reason
        assert_empty posts(server)
      end
    end
  end

  # A job's message of a wait says the job it waited for is one that a
  # runner took here, and the run stays as it is: the macOS leg of the
  # waiting case has a runner.
  def test_leaves_a_job_that_waited_for_a_job_that_got_a_runner
    with_waiting_case(macos: { "runner_name" => "GitHub Actions 1" }) do |server, runs|
      assert_equal :leave, runs.call(49_288_449_369, 1).action
      assert_empty posts(server)
    end
  end

  # Run 44536045262, attempt 1: Runtime (arm64-darwin) waited 24 minutes
  # for a macOS runner and was cancelled with no steps; the jobs that
  # need it were skipped.
  def test_runs_again_a_run_whose_only_red_job_never_got_a_runner
    with_case("44536045262-1") do |server, runs|
      assert_equal :rerun, runs.call(44_536_045_262, 1).action
      assert_equal ["POST /repos/setdef/Fledge/actions/runs/44536045262/rerun-failed-jobs"], posts(server)
    end
  end

  # Run 44513751573, attempt 1, a release commit's run: Delivery
  # (arm64-darwin) never got a runner.
  def test_runs_again_a_release_commits_run_whose_delivery_never_got_a_runner
    with_case("44513751573-1") do |server, runs|
      verdict = runs.call(44_513_751_573, 1)
      assert_equal :rerun, verdict.action
      assert_includes verdict.reason, "Delivery (arm64-darwin)"
      assert_equal 1, posts(server).size
    end
  end

  # Run 44093239386, the ruby/spec nightly of 2026-11-17: its iOS job
  # never got a runner.
  def test_runs_again_a_nightly_whose_only_red_job_never_got_a_runner
    with_case("44093239386-1") do |server, runs|
      assert_equal :rerun, runs.call(44_093_239_386, 1).action
      assert_equal 1, posts(server).size
    end
  end

  # Run 44527956502: Build (arm64-darwin) never got a runner, and an
  # Android emulator job failed a step. The failure is real, so the run
  # stays as it is.
  def test_leaves_a_run_with_a_real_failure_beside_a_job_no_runner_took
    with_case("44527956502-1") do |server, runs|
      verdict = runs.call(44_527_956_502, 1)
      assert_equal :leave, verdict.action
      assert_includes verdict.reason, "Mobile apps (Android emulator"
      assert_empty posts(server)
    end
  end

  # Run 43869914706, the ruby/spec nightly of 2026-11-16: a job failed a
  # step on a runner.
  def test_leaves_a_run_whose_job_failed_a_step
    with_case("43869914706-1") do |server, runs|
      assert_equal :leave, runs.call(43_869_914_706, 1).action
      assert_empty posts(server)
    end
  end

  # Run 43482637885: Replace libcrypt (x86_64-linux) ran seven steps and
  # was cancelled when it passed its 15 minutes.
  def test_leaves_a_run_whose_job_ran_out_of_time
    with_case("43482637885-1") do |server, runs|
      verdict = runs.call(43_482_637_885, 1)
      assert_equal :leave, verdict.action
      assert_includes verdict.reason, "Replace libcrypt (x86_64-linux)"
      assert_empty posts(server)
    end
  end

  # Run 44529389886: waiting on trunk when a newer push replaced it, so
  # cancelled with no jobs at all. The newer run covers its commits.
  def test_leaves_a_run_a_newer_push_replaced
    with_case("44529389886-1") do |server, runs|
      assert_equal :leave, runs.call(44_529_389_886, 1).action
      assert_empty posts(server)
    end
  end

  # Run 43687329712: a person cancelled it, and its waiting jobs ended as
  # a job no runner took does, cancelled with no runner and no steps.
  def test_leaves_a_run_a_person_cancelled
    with_case("43687329712-1") do |server, runs|
      assert_equal :leave, runs.call(43_687_329_712, 1).action
      assert_empty posts(server)
    end
  end

  # A run cancelled as a whole, by a person or by a newer push, stays
  # cancelled, even with a job no runner took: here run 44536045262, as
  # if it had been cancelled.
  def test_leaves_a_cancelled_run_whatever_its_jobs
    with_case("44536045262-1", conclusion: "cancelled") do |server, runs|
      verdict = runs.call(44_536_045_262, 1)
      assert_equal :leave, verdict.action
      assert_includes verdict.reason, "cancelled"
      assert_empty posts(server)
    end
  end

  # Run 43137199420: trunk's concurrency group cancelled it while its jobs
  # waited, which ends a job as a job no runner took ends, but for the
  # annotation.
  def test_leaves_a_run_its_concurrency_group_cancelled
    with_case("43137199420-1") do |server, runs|
      assert_equal :leave, runs.call(43_137_199_420, 1).action
      assert_empty posts(server)
    end
  end

  # A job cancelled with no runner and no steps is runnerless only when
  # GitHub's annotation says so: here run 44536045262's job carries in
  # turn the annotation a job of run 43687329712 got when a person
  # cancelled it, and the one a job of run 43137199420 got when its
  # concurrency group cancelled it.
  def test_leaves_a_job_no_runner_took_only_when_github_says_so
    %w[43687329712-1 43137199420-1].each do |other|
      cancelled = JSON.parse(File.read(File.join(FIXTURES, "#{other}.json"))).fetch("annotations").values.first
      with_case("44536045262-1", annotations: { "135615174861" => cancelled }) do |server, runs|
        verdict = runs.call(44_536_045_262, 1)
        assert_equal :leave, verdict.action, other
        assert_includes verdict.reason, "Runtime (arm64-darwin)"
        assert_empty posts(server)
      end
    end
  end

  # GitHub's schema lets an annotation's message be null. Such an
  # annotation says nothing, so it neither hides GitHub's own annotation
  # beside it nor stands in for it: here run 44536045262's job carries
  # one before its recorded annotations, and then only that one.
  def test_an_annotation_with_no_message_says_nothing
    recorded = JSON.parse(File.read(File.join(FIXTURES, "44536045262-1.json"))).fetch("annotations").fetch("135615174861")
    silent = { "annotation_level" => "failure", "message" => nil }
    { [silent, *recorded] => :rerun, [silent] => :leave }.each do |annotations, action|
      with_case("44536045262-1", annotations: { "135615174861" => annotations }) do |_server, runs|
        assert_equal action, runs.call(44_536_045_262, 1).action
      end
    end
  end

  # Should GitHub ever give its annotation to a job that a runner took,
  # the job is still not run again: here run 44536045262's job, with the
  # annotation, carries in turn the runner, a step, and the conclusion of
  # the job of run 43482637885 that ran out of time.
  def test_leaves_a_job_that_got_a_runner_whatever_its_annotation_says
    timed_out = JSON.parse(File.read(File.join(FIXTURES, "43482637885-1.json"))).fetch("jobs").find { |job| job["name"].start_with?("Replace libcrypt") }
    [{ "runner_name" => timed_out.fetch("runner_name") }, { "steps" => timed_out.fetch("steps").first(1) }, { "conclusion" => "failure" }].each do |change|
      with_case("44536045262-1", job: { 135_615_174_861 => change }) do |server, runs|
        assert_equal :leave, runs.call(44_536_045_262, 1).action, change.keys.first
        assert_empty posts(server)
      end
    end
  end

  # A run that fails before any job starts, as one whose workflow GitHub
  # cannot read does, has no job to run again: here run 44529389886, with
  # no jobs, as if it had failed.
  def test_leaves_a_failed_run_with_no_red_job
    with_case("44529389886-1", conclusion: "failure") do |server, runs|
      verdict = runs.call(44_529_389_886, 1)
      assert_equal :leave, verdict.action
      assert_includes verdict.reason, "no red job"
      assert_empty posts(server)
    end
  end

  # The workflow is started for trunk's own runs only, but a person can
  # start it by hand with any run, and the run is judged the same way:
  # here run 44536045262, as if it had been on a branch, and as if a
  # pull request from a branch named trunk had started it. A rerun on a
  # branch would cancel the newer run in progress there.
  def test_leaves_a_run_that_is_not_one_of_trunks_own
    [{ "head_branch" => "spike/macos" }, { "event" => "pull_request" }].each do |change|
      with_case("44536045262-1", run: change) do |server, runs|
        verdict = runs.call(44_536_045_262, 1)
        assert_equal :leave, verdict.action, change
        assert_includes verdict.reason, "trunk's own"
        assert_empty posts(server)
      end
    end
  end

  def test_leaves_a_run_that_was_run_again_since
    with_case("44536045262-1", attempt: 2) do |server, runs|
      verdict = runs.call(44_536_045_262, 1)
      assert_equal :leave, verdict.action
      assert_includes verdict.reason, "attempt 2"
      assert_empty posts(server)
    end
  end

  # A run that has needed GitHub's runner this often is not left to run
  # forever; a person looks at it.
  def test_leaves_a_run_that_has_been_run_again_enough
    attempt = RunnerlessRuns::ATTEMPTS
    with_case("44536045262-1", attempt:) do |server, runs|
      verdict = runs.call(44_536_045_262, attempt)
      assert_equal :leave, verdict.action
      assert_includes verdict.reason, "#{attempt} attempts"
      assert_empty posts(server)
    end
  end

  # A newer run of trunk checks what an older one would, and a rerun would
  # compete with it for the runner that was missing: here recorded release
  # run 44513751573 as if its message were an ordinary one, beside a newer
  # run (NEWER) in each state a run that has not ended has, and as if both
  # were runs of another followed workflow.
  def test_leaves_a_run_while_a_newer_run_of_its_workflow_goes_or_waits
    %w[ci.yml unit-macos.yml ruby-spec.yml].product(%w[requested queued pending waiting in_progress]).each do |file, status|
      path = ".github/workflows/#{file}"
      other = newer.merge("status" => status, "path" => path)
      with_case("44513751573-1", run: ORDINARY.merge("path" => path), beside: [other]) do |server, runs|
        verdict = runs.call(44_513_751_573, 1)
        assert_equal :leave, verdict.action, "#{file}, #{status}"
        assert_equal "newer run #{newer.fetch('id')} goes or waits, which checks what it would", verdict.reason
        assert_empty posts(server)
      end
    end
  end

  # A newer run that has ended competes for no runner, an older run is no
  # newer push, and a pull request's run, whose head branch can be a fork's
  # trunk, checks no commit of trunk's.
  def test_a_run_that_has_ended_an_older_one_or_a_pull_requests_does_not_hold_a_run_back
    others = [
      newer.merge("status" => "completed"),
      newer.merge("event" => "pull_request"),
      recorded_run("43687329712-1").merge("status" => "in_progress"),
    ]
    with_case("44513751573-1", run: ORDINARY, beside: others) do |server, runs|
      assert_equal :rerun, runs.call(44_513_751_573, 1).action
      assert_equal 1, posts(server).size
    end
  end

  # A release commit's run checks everything since the last release, and a
  # later commit's less: here release run 44513751573 as recorded.
  def test_runs_again_a_release_commits_run_beside_a_newer_run_of_another_commit
    with_case("44513751573-1", beside: [newer]) do |server, runs|
      assert_equal :rerun, runs.call(44_513_751_573, 1).action
      assert_equal 1, posts(server).size
    end
  end

  # The lint of a run of fast.yml is its commit's only verdict.
  def test_runs_again_a_fast_run_beside_a_newer_run_of_another_commit
    path = ".github/workflows/fast.yml"
    with_case("44513751573-1", run: ORDINARY.merge("path" => path), beside: [newer.merge("path" => path)]) do |server, runs|
      assert_equal :rerun, runs.call(44_513_751_573, 1).action
      assert_equal 1, posts(server).size
    end
  end

  # A newer run of the same commit does check what these would.
  def test_leaves_a_fast_or_release_commits_run_beside_a_newer_run_of_its_commit
    same = newer.merge("head_sha" => recorded_run("44513751573-1").fetch("head_sha"))
    [{}, ORDINARY.merge("path" => ".github/workflows/fast.yml")].each do |change|
      with_case("44513751573-1", run: change, beside: [same]) do |server, runs|
        assert_equal :leave, runs.call(44_513_751_573, 1).action, change
        assert_empty posts(server)
      end
    end
  end

  # What a workflow this does not follow checks is unknown, so its run is
  # left: here run 44536045262, as if it were a run of a workflow added
  # later.
  def test_leaves_a_run_of_a_workflow_it_does_not_know
    with_case("44536045262-1", run: { "path" => ".github/workflows/nightly.yml" }) do |server, runs|
      verdict = runs.call(44_536_045_262, 1)
      assert_equal :leave, verdict.action
      assert_includes verdict.reason, "nightly.yml"
      assert_empty posts(server)
    end
  end

  # RunnerlessRuns knows each workflow that runnerless.yml follows, and
  # tells a release commit's run as ci.yml does.
  def test_it_knows_every_workflow_it_follows_and_a_release_commit_as_ci_does
    folder = File.expand_path("../.github/workflows", __dir__)
    named = Dir[File.join(folder, "*.yml")].to_h { |file| [YAML.load_file(file, aliases: true).fetch("name"), ".github/workflows/#{File.basename(file)}"] }
    # YAML 1.1, which Psych reads, takes the key "on" for true.
    followed = YAML.load_file(File.join(folder, "runnerless.yml"), aliases: true).fetch(true).fetch("workflow_run").fetch("workflows")

    followed.each { |name| assert_match RunnerlessRuns::FOLLOWED, named.fetch(name) }
    ci = File.read(File.join(folder, "ci.yml"))
    assert_includes ci, "startsWith(github.event.head_commit.message, '#{RunnerlessRuns::RELEASE}')"
  end

  # With dry_run, it says what it would do and asks GitHub for nothing
  # but reads.
  def test_a_dry_run_changes_nothing
    with_case("44536045262-1", dry_run: true) do |server, runs|
      assert_equal :rerun, runs.call(44_536_045_262, 1).action
      assert_empty posts(server)
    end
  end

  # Serves the recorded answers of case +name+, changed only as the
  # keywords say: the run's +attempt+ and +conclusion+, other fields of
  # the +run+, the other runs of its workflow +beside+ it, a job's +annotations+,
  # and fields of a +job+.
  private def with_case(name, attempt: nil, conclusion: nil, run: {}, beside: [], dry_run: false, annotations: {}, job: {})
    recorded = JSON.parse(File.read(File.join(FIXTURES, "#{name}.json")))
    recorded["annotations"] = recorded.fetch("annotations").merge(annotations)
    run = recorded.fetch("run").merge(run)
    run = run.merge("run_attempt" => attempt) if attempt
    run = run.merge("conclusion" => conclusion) if conclusion
    id = run.fetch("id")
    jobs = recorded.fetch("jobs").map { |each| each.merge(job.fetch(each.fetch("id"), {})) }
    routes = {
      "/repos/setdef/Fledge/actions/runs/#{id}" => [200, {}, JSON.generate(run)],
      "/repos/setdef/Fledge/actions/runs/#{id}/rerun-failed-jobs" => [201, {}, "{}"],
      listing_path(run) => [200, {}, JSON.generate(total_count: beside.size, workflow_runs: beside)],
    }
    (jobs.empty? ? [[]] : jobs.each_slice(RunnerlessRuns::PER_PAGE)).each.with_index(1) do |page, number|
      routes[jobs_path(id, recorded.fetch("attempt"), number)] = [200, {}, JSON.generate(total_count: jobs.size, jobs: page)]
    end
    recorded.fetch("annotations").each do |job, annotations|
      routes["/repos/setdef/Fledge/check-runs/#{job}/annotations?per_page=#{RunnerlessRuns::PER_PAGE}&page=1"] = [200, {}, JSON.generate(annotations)]
    end
    server = LoopbackServer.new(routes)
    yield server, RunnerlessRuns.new(repository: "setdef/Fledge", token: "secret", api: server.url(""), pause: 0, dry_run:)
  ensure
    server&.stop
  end

  # Run 49288449369 as a run on trunk that has failed, with its x86_64
  # Linux leg failed on the message PassedSteps#wait gives when the arm64
  # macOS leg, which no runner took, has ended: the other jobs are as
  # recorded, except that the jobs the hand cancellation skipped are
  # skipped as a failed run skips them. Changed only as the keywords say:
  # the +message+ of the Linux leg's annotation, the +annotations+ of any
  # leg, and fields of the +macos+ and +windows+ legs.
  private def with_waiting_case(message: nil, macos: {}, windows: {}, annotations: {}, &)
    message ||= "#{PassedSteps.ended_prefix('Check (arm64 macOS)')} cancelled, and run 49288449369 lists no runtime-arm64-darwin"
    linux = { "conclusion" => "failure" }
    skipped = { "conclusion" => "skipped" }
    with_case("49288449369-1", conclusion: "failure", attempt: 1, run: { "status" => "completed" },
      annotations: { "151659096709" => [annotation(message)], "151659096696" => [annotation("Process completed with exit code 1.")] }.merge(annotations),
      job: { 151_659_096_709 => linux, 151_659_096_779 => macos, 151_659_096_696 => windows, 151_685_512_479 => skipped }, &)
  end

  # What GitHub says of a leg that fail-fast cancelled, as recorded for
  # run 49303627272, KEY and all.
  private def fail_fast_annotations
    [annotation('The strategy configuration was canceled because "check.windows-x64_x64_Windows_w" failed'), annotation("The operation was canceled.")]
  end

  private def annotation(message)
    { "annotation_level" => "failure", "message" => message }
  end

  private def recorded_run(name)
    JSON.parse(File.read(File.join(FIXTURES, "#{name}.json"))).fetch("run")
  end

  # A newer run of CI beside release run 44513751573 (NEWER below): recorded
  # run 44527956502, pushed after it, with only its status and conclusion
  # changed to a waiting run's.
  private def newer
    JSON.parse(File.read(File.join(FIXTURES, "pending-beside-44513751573-1.json"))).fetch("run")
  end

  private def posts(server)
    server.calls.select { |call| call.start_with?("POST ") }
  end

  private def listing_path(run)
    "/repos/setdef/Fledge/actions/workflows/#{run.fetch('workflow_id')}/runs?branch=trunk&per_page=#{RunnerlessRuns::PER_PAGE}&page=1"
  end

  private def jobs_path(id, attempt, page)
    "/repos/setdef/Fledge/actions/runs/#{id}/attempts/#{attempt}/jobs?per_page=#{RunnerlessRuns::PER_PAGE}&page=#{page}"
  end
end
