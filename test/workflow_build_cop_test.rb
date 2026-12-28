# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# build-cop.yml: Cutter's build cop, at the commit ci.yml pins Cutter at.
class WorkflowBuildCopTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  CUTTER = %r{\Asetdef/Cutter/\.github/workflows/(?<workflow>[\w-]+)\.yml@(?<commit>\h{40})\z}

  # The cop takes back the commits that the prepare job makes, and runs a
  # release job that GitHub failed again, and knows both by their form.
  def test_the_build_cop_is_cutters_at_the_commit_ci_yml_pins
    cop = CUTTER.match(job("build-cop").fetch("uses"))
    release = CUTTER.match(workflow("ci.yml").dig("jobs", "release", "uses"))

    assert_equal "build-cop", cop[:workflow]
    assert_equal release[:commit], cop[:commit]
  end

  # GitHub doesn't start a workflow whose caller grants less than its jobs
  # ask for.
  def test_the_cop_may_push_start_runs_and_file_issues
    assert_equal({ "contents" => "write", "actions" => "write", "issues" => "write" }, job("build-cop").fetch("permissions"))
  end

  # The cop runs the workflow it is given again, and judges its runs.
  def test_the_cop_follows_the_workflow_that_releases
    ci = workflow("ci.yml")

    assert_equal "ci.yml", job("build-cop").dig("with", "workflow")
    # YAML 1.1 reads the key "on" as true.
    assert_equal [ci.fetch("name")], workflow("build-cop.yml").dig(true, "workflow_run", "workflows")
    assert_includes ci.fetch(true).keys, "workflow_dispatch"
  end

  # A job that never got a runner is run again by one tool. The cop does so
  # for the runs of CI, and has no setting that leaves them out.
  def test_runnerless_yml_leaves_ci_to_the_cop
    refute_includes workflow("runnerless.yml").dig(true, "workflow_run", "workflows"), workflow("ci.yml").fetch("name")
  end

  private def job(name) = workflow("build-cop.yml").dig("jobs", name)

  private def workflow(name)
    YAML.load_file(File.join(ROOT, ".github", "workflows", name), aliases: true)
  end
end
