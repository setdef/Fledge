# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/token_job"
require "yaml"

# cut.yml's three jobs. Its tag is pushed with a token of the release App,
# and no process may hold that token on a runner where code from the
# checkout or an upstream runs (issue 393). So the check, which runs the
# tasks and the tools mise installs, hands the commit and version on; a
# job on a runner of its own tags the commit with inline scripts of git
# and actions pinned by SHA alone; and a third waits for release.yml with
# no token of the App.
class WorkflowCutTest < Minitest::Test
  include TokenJob

  WORKFLOWS = File.expand_path("../.github/workflows", __dir__)

  # The actions the tag job may run, each pinned by SHA.
  TAG_ACTIONS = %w[actions/checkout actions/create-github-app-token].freeze

  def test_the_check_and_the_wait_name_no_environment_and_read_no_secret
    %w[check wait].each { |name| refute_environment_and_secret job(name) }
  end

  def test_the_jobs_run_in_turn
    refute job("check").key?("needs")
    assert_equal "check", job("tag").fetch("needs")
    assert_equal "tag", job("wait").fetch("needs")
  end

  def test_the_tag_job_runs_in_the_environment_that_holds_the_apps_key_when_the_run_publishes
    tag = job("tag")

    assert_equal "ubuntu-24.04", tag.fetch("runs-on")
    assert_equal "release", tag.fetch("environment")
    assert_equal "inputs.publish", tag.fetch("if")
    assert_equal({ "contents" => "read" }, tag.fetch("permissions"))
  end

  def test_the_check_hands_the_commit_and_version_on_through_the_tag_job_to_the_wait
    assert_equal({ "commit" => "${{ steps.check.outputs.commit }}", "version" => "${{ steps.check.outputs.version }}" }, job("check").fetch("outputs"))
    assert_equal({ "commit" => "${{ steps.take.outputs.commit }}", "version" => "${{ steps.take.outputs.version }}" }, job("tag").fetch("outputs"))
    assert_equal "${{ needs.tag.outputs.commit }}", job("wait").dig("env", "COMMIT")
    assert_equal "${{ needs.tag.outputs.version }}", job("wait").dig("env", "VERSION")
  end

  def test_the_tag_job_runs_no_code_from_the_repository_or_an_upstream
    assert_no_code_from_the_repository job("tag"), TAG_ACTIONS
  end

  def test_the_tag_job_keeps_no_credentials_from_its_checkout_of_trunk
    checkout = job("tag").fetch("steps").find { |each| each["uses"].to_s.start_with?("actions/checkout@") }

    assert_equal({ "ref" => "trunk", "fetch-depth" => 0, "persist-credentials" => false }, checkout.fetch("with"))
  end

  # A tag at a commit whose workflow files differ from trunk's tip is
  # refused to a token without the workflows permission (Cutter's
  # docs/reference/release.md), and a commit cut.yml releases may be
  # older than the tip.
  def test_the_token_may_write_contents_and_workflows_and_nothing_else
    mint = step("tag", "tag-token")

    assert_equal "${{ vars.RELEASE_APP_ID }}", mint.dig("with", "app-id")
    assert_equal "${{ secrets.RELEASE_APP_PRIVATE_KEY }}", mint.dig("with", "private-key")
    assert_equal({ "permission-contents" => "write", "permission-workflows" => "write" }, mint.fetch("with").except("app-id", "private-key"))
  end

  # The token reaches the push alone, after the commit and version are
  # checked, and the push is the job's last step.
  def test_the_push_gets_the_token_and_no_other_step_does
    steps = job("tag").fetch("steps")
    given = steps.select { |each| YAML.dump(each).include?("steps.tag-token.outputs.token") }

    assert_equal [step("tag", "push")], given
    assert_equal "${{ steps.tag-token.outputs.token }}", step("tag", "push").dig("env", "TAG_TOKEN")
    assert_operator steps.index(step("tag", "take")), :<, steps.index(step("tag", "tag-token"))
    assert_equal steps.last, step("tag", "push")
  end

  def test_the_wait_has_the_runs_own_token_to_read_runs_and_nothing_to_write
    wait = job("wait")

    assert_equal({ "contents" => "read", "actions" => "read" }, wait.fetch("permissions"))
    assert_equal "${{ github.token }}", wait.dig("env", "GH_TOKEN")
  end

  private def job(name)
    YAML.safe_load_file(File.join(WORKFLOWS, "cut.yml"), aliases: true).dig("jobs", name) || flunk("no job #{name}")
  end

  private def step(job, id)
    job(job).fetch("steps").find { |each| each["id"] == id } || flunk("no step #{id} in #{job}")
  end
end
