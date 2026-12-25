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

  def test_the_push_job_runs_no_code_from_the_repository_or_an_upstream
    assert_no_code_from_the_repository job("push"), PUSH_ACTIONS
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

  # mise gives a variable that names a tool's folder only once the tool
  # is installed, and the move's checks read a Mac's ruby with the LLVM
  # that FLEDGE_LLVM names (tasks/pin_check.rb).
  def test_the_watch_takes_the_environment_once_every_tool_is_installed
    steps = job("watch").fetch("steps")
    setup = steps.index { |each| each["run"] == "mise run setup" }
    environment = steps.rindex { |each| each["uses"].to_s.start_with?("jdx/mise-action@") }
    moves = steps.index { |each| each["run"] == ".github/scripts/pin-watch.sh" }

    assert_operator setup, :<, environment
    assert_operator environment, :<, moves
  end

  private def job(name)
    YAML.safe_load_file(File.join(WORKFLOWS, "pin-watch.yml"), aliases: true).dig("jobs", name) || flunk("no job #{name}")
  end

  private def step(job, id)
    job(job).fetch("steps").find { |each| each["id"] == id } || flunk("no step #{id} in #{job}")
  end
end
