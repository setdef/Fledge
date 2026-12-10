# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# pin-watch.yml pushes the day's moves with the release App's token: a push
# with the run's own token starts no run of ci.yml (issue 348), so trunk's
# next run would never prove the moves, nor Cutter release them.
class WorkflowPinWatchTest < Minitest::Test
  WORKFLOWS = File.expand_path("../.github/workflows", __dir__)

  def test_the_job_may_use_the_environment_that_holds_the_apps_key
    assert_equal "release", job("pin-watch.yml", "watch").fetch("environment")
  end

  def test_the_token_comes_from_the_app_cut_uses_and_may_only_write_contents_and_workflows
    mint = step("Mint a token for the push")
    cut = job("cut.yml", "cut").fetch("steps").find { |s| s["id"] == "tag-token" }

    assert_equal cut.fetch("uses"), mint.fetch("uses")
    assert_equal cut.dig("with", "app-id"), mint.dig("with", "app-id")
    assert_equal cut.dig("with", "private-key"), mint.dig("with", "private-key")
    assert_equal({ "permission-contents" => "write", "permission-workflows" => "write" },
      mint.fetch("with").except("app-id", "private-key"))
  end

  # The App is asked for a token only for a run that pushes.
  def test_the_token_is_minted_only_for_a_run_that_pushes
    assert_equal "github.event_name != 'workflow_dispatch' || inputs.push", step("Mint a token for the push").fetch("if")
  end

  def test_the_script_gets_the_token_as_its_push_token_and_the_run_token_stays_the_one_gh_uses
    env = step("Watch, move, check, and push").fetch("env")

    assert_equal "push-token", step("Mint a token for the push").fetch("id")
    assert_equal "${{ steps.push-token.outputs.token }}", env.fetch("PIN_WATCH_PUSH_TOKEN")
    assert_equal "${{ github.token }}", env.fetch("GH_TOKEN")
  end

  # The checkout's own credentials, the run's token as an extra header
  # for github.com, would take the place of the token in the push's URL.
  def test_the_checkout_keeps_no_credentials_for_the_push_to_override
    checkout = job("pin-watch.yml", "watch").fetch("steps").first

    assert_match(%r{\Aactions/checkout@}, checkout.fetch("uses"))
    assert_equal false, checkout.dig("with", "persist-credentials")
  end

  private def job(file, name)
    YAML.safe_load_file(File.join(WORKFLOWS, file), aliases: true).dig("jobs", name)
  end

  private def step(name)
    job("pin-watch.yml", "watch").fetch("steps").find { |s| s["name"] == name } || flunk("no step #{name}")
  end
end
