# frozen_string_literal: true

require_relative "../test_helper"
require "json"
require "open3"
require "time"

# .github/scripts/outfit-watch.sh, run as outfit-watch.yml runs it, on a
# checkout that holds runtime/sources.yml, with gh replaced by a file
# that answers from the files each test writes and writes down what it
# was asked. The script starts a run of the pin watch when Outfit has
# published a release newer than the pin, unless a run of the pin watch
# is under way or started since that release, within the last 3 hours.
class OutfitWatchScriptTest < Minitest::Test
  SCRIPT = File.expand_path("../../.github/scripts/outfit-watch.sh", __dir__)

  SOURCES = <<~YAML
    tool:
      version: 0.4.0

    outfit:
      version: 0.3.2
      platforms: {}

    other:
      version: 0.4.0
  YAML

  FAKE_GH = <<~SH
    #!/bin/sh
    echo "$@" >>"DIR/gh.log"
    case "$*" in
    "api repos/outfit-rb/builds/releases/latest") cat "DIR/release.json" ;;
    "api repos/setdef/Fledge/actions/workflows/pin-watch.yml/runs?per_page=30") cat "DIR/runs.json" ;;
    "workflow run"*) ;;
    *) echo "gh: unexpected $*" >&2; exit 1 ;;
    esac
  SH

  def setup
    @dir = Dir.mktmpdir("outfit-watch")
    @work = File.join(@dir, "work")
    FileUtils.mkdir_p(File.join(@work, "runtime"))
    File.write(File.join(@work, "runtime", "sources.yml"), SOURCES)
    FileUtils.mkdir_p(File.join(@dir, "bin"))
    File.write(File.join(@dir, "bin", "gh"), FAKE_GH.gsub("DIR", @dir), perm: 0o755)
    runs
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def test_a_release_newer_than_the_pin_starts_the_pin_watch_on_trunk_with_its_push
    release("v0.4.0", hours_ago: 1)

    out, status = watch

    assert_predicate status, :success?, out
    assert_includes dispatches, "workflow run pin-watch.yml --repo setdef/Fledge --ref trunk -f push=true"
    assert_includes out, "v0.4.0"
  end

  def test_the_pin_at_outfits_newest_release_starts_nothing
    release("v0.3.2", hours_ago: 30)

    out, status = watch

    assert_predicate status, :success?, out
    assert_empty dispatches
  end

  def test_a_run_of_the_pin_watch_under_way_starts_nothing
    release("v0.4.0", hours_ago: 5)
    runs({ "status" => "in_progress", "hours_ago" => 4 })

    out, status = watch

    assert_predicate status, :success?, out
    assert_empty dispatches
  end

  def test_a_run_started_since_the_release_within_three_hours_starts_nothing
    release("v0.4.0", hours_ago: 2)
    runs({ "status" => "completed", "hours_ago" => 1 })

    out, status = watch

    assert_predicate status, :success?, out
    assert_empty dispatches
  end

  # The run before the release can't have seen it, however recent.
  def test_a_run_started_before_the_release_doesnt_count
    release("v0.4.0", hours_ago: 0.5)
    runs({ "status" => "completed", "hours_ago" => 1 })

    out, status = watch

    assert_predicate status, :success?, out
    refute_empty dispatches
  end

  # A run since the release that left the pin behind, such as one that
  # trunk moved under every try, is tried again 3 hours after it started.
  def test_a_run_since_the_release_more_than_three_hours_ago_is_tried_again
    release("v0.4.0", hours_ago: 10)
    runs({ "status" => "completed", "hours_ago" => 4 })

    out, status = watch

    assert_predicate status, :success?, out
    refute_empty dispatches
  end

  def test_an_answer_gh_cant_give_fails_the_run
    release("v0.4.0", hours_ago: 1)
    File.delete(File.join(@dir, "runs.json"))

    _, status = watch

    refute_predicate status, :success?
    assert_empty dispatches
  end

  private def release(tag, hours_ago:)
    File.write(File.join(@dir, "release.json"), JSON.generate("tag_name" => tag, "published_at" => ago(hours_ago)))
  end

  private def runs(*runs)
    File.write(File.join(@dir, "runs.json"), JSON.generate("workflow_runs" => runs.map do |run|
      { "status" => run.fetch("status"), "created_at" => ago(run.fetch("hours_ago")) }
    end))
  end

  private def ago(hours) = (Time.now.utc - (hours * 3600)).iso8601

  private def dispatches
    log = File.join(@dir, "gh.log")
    File.exist?(log) ? File.readlines(log, chomp: true).grep(/\Aworkflow run /) : []
  end

  private def watch
    env = {
      "PATH" => "#{File.join(@dir, 'bin')}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}",
      "GITHUB_REPOSITORY" => "setdef/Fledge",
      "GITHUB_STEP_SUMMARY" => nil,
    }
    Open3.capture2e(env, "bash", SCRIPT, chdir: @work)
  end
end
