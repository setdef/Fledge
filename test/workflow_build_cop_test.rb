# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# build-cop.yml: Cutter's build cop, at the commit ci.yml pins Cutter at,
# with its revert off.
class WorkflowBuildCopTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  CUTTER = %r{\Asetdef/Cutter/\.github/workflows/(?<workflow>[\w-]+)\.yml@(?<commit>\h{40})\z}

  # Cutter's release refuses to release when its version and release
  # jobs pin different commits of it, and the build cop answers to the
  # same docs.
  def test_the_build_cop_is_cutters_at_the_commit_ci_yml_pins
    cop = CUTTER.match(job("build-cop").fetch("uses"))
    release = CUTTER.match(workflow("ci.yml").dig("jobs", "release", "uses"))

    assert_equal "build-cop", cop[:workflow]
    assert_equal release[:commit], cop[:commit]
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
