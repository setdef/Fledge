# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# build-cop.yml: Cutter's build cop, at the commit ci.yml pins Cutter at,
# with its revert off.
class WorkflowBuildCopTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  CUTTER = %r{\Asetdef/Cutter/\.github/workflows/(?<workflow>[\w-]+)\.yml@(?<commit>\h{40})\z}

  def test_it_follows_ci_on_trunk_and_on_a_schedule
    on = workflow("build-cop.yml").fetch(true)
    trigger = on.fetch("workflow_run")

    assert_equal [workflow("ci.yml").fetch("name")], trigger.fetch("workflows")
    assert_equal ["trunk"], trigger.fetch("branches")
    assert_equal ["completed"], trigger.fetch("types")
    refute_empty on.fetch("schedule")
  end

  # The build cop starts runs on bisect/ branches, and on trunk after a
  # revert, with workflow_dispatch.
  def test_ci_runs_on_the_dispatch_the_cop_starts
    assert workflow("ci.yml").fetch(true).key?("workflow_dispatch")
  end

  # Cutter's release refuses to release when its version and release
  # jobs pin different commits of it, and the build cop answers to the
  # same docs.
  def test_the_build_cop_is_cutters_at_the_commit_ci_yml_pins
    cop = CUTTER.match(job("build-cop").fetch("uses"))
    release = CUTTER.match(workflow("ci.yml").dig("jobs", "release", "uses"))

    assert_equal "build-cop", cop[:workflow]
    assert_equal release[:commit], cop[:commit]
  end

  # Until issue 96's proof, it runs nothing again, pushes nothing, and
  # starts nothing, so it has no more than reading (Cutter's
  # "Permissions"). Raising both to write and granting issues: write
  # belong to the change that turns the revert on, since GitHub fixes a
  # called workflow's permissions in its caller.
  def test_its_revert_is_off_and_it_may_only_read
    cop = job("build-cop")

    assert_equal false, cop.dig("with", "revert")
    assert_equal({ "contents" => "read", "actions" => "read" }, cop.fetch("permissions"))
    assert_equal({}, workflow("build-cop.yml").fetch("permissions"))
  end

  # A revert that changes a workflow file needs the App that ci.yml's
  # release job uses: its ID in the repository variable that job reads,
  # and its key, a secret of the environment release. A calling job
  # can't name an environment, so Cutter's job does, through
  # app-environment.
  def test_it_gives_cutter_the_app_that_the_release_job_does
    cop = job("build-cop")
    release = workflow("ci.yml").dig("jobs", "release")

    assert_equal release.dig("with", "app-id"), cop.dig("with", "app-id")
    assert_equal "${{ vars.RELEASE_APP_ID }}", cop.dig("with", "app-id")
    assert_equal "release", cop.dig("with", "app-environment")
    assert_equal release.fetch("secrets"), cop.fetch("secrets")
    assert_equal({ "app-private-key" => "${{ secrets.RELEASE_APP_PRIVATE_KEY }}" }, cop.fetch("secrets"))
  end

  # Cutter's watch job starts the build cop again, with workflow_dispatch,
  # when a run the build cop started ends. GitHub refuses that to a
  # workflow without the trigger.
  def test_it_watches_the_runs_it_starts_and_can_be_started_again
    assert_equal true, job("build-cop").dig("with", "watch")
    assert workflow("build-cop.yml").fetch(true).key?("workflow_dispatch")
  end

  # ci.yml runs on pushes to no branch but trunk, and Cutter's default would
  # guard release/ branches too.
  def test_it_guards_trunk
    assert_equal "trunk", job("build-cop").dig("with", "branches")
    assert_equal ["trunk"], workflow("ci.yml").dig(true, "push", "branches")
  end

  # The cop judges every red run of trunk, whichever jobs failed: no run
  # of CI is red because trunk's licensing record is behind
  # (licensing-record.yml), so no job of Fledge's answers for a red run in
  # the cop's place.
  def test_the_cop_is_its_only_job_and_waits_on_nothing
    assert_equal ["build-cop"], workflow("build-cop.yml").fetch("jobs").keys
    refute job("build-cop").key?("needs")
    assert_equal "github.event_name != 'workflow_run' || github.event.workflow_run.event != 'pull_request'", job("build-cop").fetch("if")
  end

  # A job that never got a runner is run again by one tool. Cutter's
  # build cop, with its revert on, runs the failed jobs of trunk's newest
  # finished red run of CI again, whichever jobs failed, and no input of
  # it leaves a run out, so runnerless.yml follows CI only while the
  # cop's revert is off.
  def test_runnerless_yml_follows_ci_only_while_the_cops_revert_is_off
    runnerless = File.join(ROOT, ".github", "workflows", "runnerless.yml")
    follows = File.exist?(runnerless) && workflow("runnerless.yml").dig(true, "workflow_run", "workflows").include?(workflow("ci.yml").fetch("name"))

    assert_equal !job("build-cop").dig("with", "revert"), follows
  end

  private def job(name) = workflow("build-cop.yml").dig("jobs", name)

  private def workflow(name)
    YAML.load_file(File.join(ROOT, ".github", "workflows", name), aliases: true)
  end
end
