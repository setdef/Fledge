# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/quarantine"
require "json"
require "open3"
require "time"

# .github/scripts/misses-watch.sh, run as misses-watch.yml runs it, on a
# checkout that holds .github/workflows/misses.yml, with gh replaced by a
# file that answers from the files each test writes and writes down what
# it was asked. The script starts a run of misses.yml when none started
# since the latest time of day its schedule is set for, 3 hours after that time.
class MissesWatchScriptTest < Minitest::Test
  include Quarantine

  SCRIPT = File.expand_path("../../.github/scripts/misses-watch.sh", __dir__)

  MISSES = <<~YAML
    name: Misses

    on:
      schedule:
        - cron: "%<cron>s"
      workflow_dispatch:
  YAML

  FAKE_GH = <<~SH
    #!/bin/sh
    echo "$@" >>"DIR/gh.log"
    case "$*" in
    "api repos/setdef/Fledge/actions/workflows/misses.yml/runs?per_page=30") cat "DIR/runs.json" ;;
    "workflow run"*) ;;
    *) echo "gh: unexpected $*" >&2; exit 1 ;;
    esac
  SH

  # Midnight starting the day the tests happen on. A test gives a time as hours after it, so 6.5 is 06:30.
  DAY = Time.utc(2026, 12, 17)

  def setup
    @dir = Dir.mktmpdir("misses-watch")
    @work = File.join(@dir, "work")
    FileUtils.mkdir_p(File.join(@work, ".github", "workflows"))
    FileUtils.mkdir_p(File.join(@dir, "bin"))
    File.write(File.join(@dir, "bin", "gh"), FAKE_GH.gsub("DIR", @dir), perm: 0o755)
    schedule("17 3 * * *")
    runs
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def test_no_run_since_the_scheduled_time_starts_one_on_trunk_after_three_hours
    out, status = watch(at: 6.5)

    assert_predicate status, :success?, out
    assert_equal ["workflow run misses.yml --repo setdef/Fledge --ref trunk"], dispatches
    assert_includes out, "::warning::"
  end

  def test_the_first_three_hours_after_the_scheduled_time_start_nothing
    out, status = watch(at: 6.0)

    assert_predicate status, :success?, out
    assert_empty dispatches
  end

  def test_a_run_since_the_scheduled_time_starts_nothing_whatever_its_result
    runs({ "status" => "completed", "at" => 3.3 })

    out, status = watch(at: 9)

    assert_predicate status, :success?, out
    assert_empty dispatches
  end

  def test_a_run_at_the_scheduled_time_counts
    runs({ "status" => "completed", "at" => 3 + (17 / 60.0) })

    _, status = watch(at: 9)

    assert_predicate status, :success?
    assert_empty dispatches
  end

  def test_a_run_before_the_scheduled_time_that_has_ended_doesnt_count
    runs({ "status" => "completed", "at" => 3.2 })

    _, status = watch(at: 9)

    assert_predicate status, :success?
    refute_empty dispatches
  end

  # Yesterday's run can go on for hours into today.
  def test_a_run_from_before_the_scheduled_time_that_is_under_way_counts
    runs({ "status" => "in_progress", "at" => 3.2 })

    _, status = watch(at: 9)

    assert_predicate status, :success?
    assert_empty dispatches
  end

  # At 01:00 the latest scheduled time is yesterday's.
  def test_before_the_days_scheduled_time_a_run_since_yesterdays_counts
    runs({ "status" => "completed", "at" => -20 })

    _, status = watch(at: 1)

    assert_predicate status, :success?
    assert_empty dispatches
  end

  def test_before_the_days_scheduled_time_no_run_since_yesterdays_starts_one
    runs({ "status" => "completed", "at" => -30 })

    _, status = watch(at: 1)

    assert_predicate status, :success?
    refute_empty dispatches
  end

  def test_it_reads_the_scheduled_time_from_misses_yml
    schedule("05 22 * * *")
    runs({ "status" => "completed", "at" => 21 })

    _, status = watch(at: 23)

    assert_predicate status, :success?
    assert_empty dispatches
  end

  def test_a_schedule_it_cant_read_fails_the_run
    schedule("17 */3 * * *")

    _, status = watch(at: 9)

    refute_predicate status, :success?
    assert_empty dispatches
  end

  def test_an_answer_gh_cant_give_fails_the_run
    File.delete(File.join(@dir, "runs.json"))

    _, status = watch(at: 9)

    refute_predicate status, :success?
    assert_empty dispatches
  end

  private def schedule(cron)
    File.write(File.join(@work, ".github/workflows/misses.yml"), format(MISSES, cron:))
  end

  private def runs(*runs)
    File.write(File.join(@dir, "runs.json"), JSON.generate("workflow_runs" => runs.map do |run|
      { "status" => run.fetch("status"), "created_at" => (DAY + (run.fetch("at") * 3600).round).iso8601 }
    end))
  end

  private def dispatches
    log = File.join(@dir, "gh.log")
    File.exist?(log) ? File.readlines(log, chomp: true).grep(/\Aworkflow run /) : []
  end

  private def watch(at:)
    env = {
      "PATH" => "#{File.join(@dir, 'bin')}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}",
      "GITHUB_REPOSITORY" => "setdef/Fledge",
      "GITHUB_STEP_SUMMARY" => nil,
      "WATCH_NOW" => (DAY.to_i + (at * 3600)).to_i.to_s,
    }
    out, status = Open3.capture2e(env, "bash", "-x", SCRIPT, chdir: @work)
    assert_bash_exited(status, out)
    [out, status]
  end

  # On Windows on ARM64 in CI, bash running the script once ended without
  # an exit status, with a cause not yet known (setdef/Fledge#567). Only
  # there is that failure quarantined; take the quarantine out once the
  # cause is fixed. Ruby on Windows reports SIGSEGV for every exit code
  # from 0xC0000000 up that it has no other signal for (win32/win32.c,
  # poll_child_status), so the raw status, which keeps the code's low 24
  # bits above the signal, and the end of bash -x's trace say more than
  # the signal does.
  private def assert_bash_exited(status, out)
    quarantined(issue: 567, on: "aarch64-mingw-ucrt") do
      assert status.exited?,
        "misses-watch.sh did not exit: #{status.inspect}, raw status 0x#{status.to_i.to_s(16)}\n#{out.lines.last(25).join}"
    end
  end
end
