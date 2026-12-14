# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/token_job"
require "yaml"

# pin-watch.yml's two jobs. A push made with the run's own token doesn't
# start a run of ci.yml (issue 348), so the moves are pushed with a token
# of the release App. No process may hold that token on a runner where
# code from the checkout or an upstream runs, so the watch, which runs the
# tasks, the gate, and the tools mise installs, hands its moves on as an
# artifact, and a job on a runner of its own pushes them, with inline
# scripts of git and actions pinned by SHA alone.
class WorkflowPinWatchTest < Minitest::Test
  include TokenJob

  WORKFLOWS = File.expand_path("../.github/workflows", __dir__)

  # The actions the push job may run, each pinned by SHA.
  PUSH_ACTIONS = %w[actions/checkout actions/download-artifact actions/create-github-app-token].freeze

  def test_the_watch_job_names_no_environment_and_reads_no_secret
    refute_environment_and_secret job("watch")
  end

  # The watch writes only the issues for held pins: the push job's token
  # alone pushes, and no release is made.
  def test_the_watch_job_writes_issues_and_reads_everything_else_it_needs
    assert_equal({ "contents" => "read", "issues" => "write", "actions" => "read" }, job("watch").fetch("permissions"))
  end

  def test_the_push_job_runs_after_the_watch_on_a_runner_of_its_own_in_the_environment_that_holds_the_apps_key
    push = job("push")

    assert_equal "watch", push.fetch("needs")
    assert_equal "ubuntu-24.04", push.fetch("runs-on")
    assert_equal "release", push.fetch("environment")
    assert_equal({ "contents" => "read" }, push.fetch("permissions"))
  end

  # The watch fails when a person is needed, and its other moves are
  # pushed all the same.
  def test_the_push_job_runs_when_the_watch_handed_moves_on_even_if_it_failed
    assert_equal "${{ !cancelled() && needs.watch.outputs.moved == 'true' }}", job("push").fetch("if")
    assert_equal "${{ steps.moves.outputs.moved }}", job("watch").dig("outputs", "moved")
    assert_equal "${{ !cancelled() }}", step("watch", "moves").fetch("if")
  end

  # A move that fails the gate is left out, and its output is the only
  # record of why.
  def test_the_watch_job_keeps_the_whole_output_of_each_gate_that_failed
    artifact = job("watch").fetch("steps").find { |each| each.dig("with", "name") == "pin-watch" }

    assert_equal ["tmp/pin-watch.json", "tmp/pin-gates-failed"], artifact.dig("with", "path").lines(chomp: true)
    assert_equal "always()", artifact.fetch("if")
  end

  def test_the_push_job_runs_no_code_from_the_repository_or_an_upstream
    assert_no_code_from_the_repository job("push"), PUSH_ACTIONS
  end

  def test_the_push_job_keeps_no_credentials_from_its_checkout_of_trunk
    checkout = job("push").fetch("steps").find { |each| each["uses"].to_s.start_with?("actions/checkout@") }

    assert_equal({ "ref" => "trunk", "fetch-depth" => 0, "persist-credentials" => false }, checkout.fetch("with"))
  end

  # The token comes from the App that ci.yml gives Cutter, and may write
  # contents alone: no move changes a workflow (test/pin_move_test.rb).
  def test_the_token_comes_from_the_app_the_release_job_uses_and_may_only_write_contents
    mint = step("push", "push-token")
    release = YAML.safe_load_file(File.join(WORKFLOWS, "ci.yml"), aliases: true).dig("jobs", "release")

    assert_equal release.dig("with", "app-id"), mint.dig("with", "app-id")
    assert_equal release.dig("secrets", "app-private-key"), mint.dig("with", "private-key")
    assert_equal({ "permission-contents" => "write" }, mint.fetch("with").except("app-id", "private-key"))
  end

  # The token reaches the push alone, after the moves are taken from the
  # bundle and checked.
  def test_the_push_gets_the_token_and_no_other_step_does
    steps = job("push").fetch("steps")
    given = steps.select { |each| YAML.dump(each).include?("steps.push-token.outputs.token") }

    assert_equal [step("push", "push")], given
    assert_equal "${{ steps.push-token.outputs.token }}", step("push", "push").dig("env", "PUSH_TOKEN")
    assert_operator steps.index(step("push", "take")), :<, steps.index(step("push", "push-token"))
    assert_equal steps.last, step("push", "push")
  end

  private def job(name)
    YAML.safe_load_file(File.join(WORKFLOWS, "pin-watch.yml"), aliases: true).dig("jobs", name) || flunk("no job #{name}")
  end

  private def step(job, id)
    job(job).fetch("steps").find { |each| each["id"] == id } || flunk("no step #{id} in #{job}")
  end
end
