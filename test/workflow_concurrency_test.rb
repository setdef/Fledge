# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# How CI's runs queue: a push to trunk never
# cancels a run in progress there, a release or pin commit's run waits
# behind no other run and no push replaces it, and the fast tier runs
# on every push to trunk and judges each alone.
class WorkflowConcurrencyTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  # Only a branch other than trunk cancels the run in progress. The
  # expressions name trunk, since the default branch may be another one.
  BRANCHES_ONLY = "${{ github.ref != 'refs/heads/trunk' }}"

  # A tag's run, which publishes a release, is canceled by none either.
  BRANCHES_AND_NO_TAG = "${{ github.ref != 'refs/heads/trunk' && github.ref_type != 'tag' }}"

  # The fast tier's workflow: the lint and the Linux and Windows unit
  # tests.
  FAST_TIER = %w[fast.yml].freeze

  # The part of ci.yml's group that names a group for the commit of a
  # dispatched run, or of an attempt after the first, on trunk.
  OWN_ON_TRUNK = "github.ref == 'refs/heads/trunk' " \
    "&& (github.event_name == 'workflow_dispatch' || github.run_attempt != '1')"

  # With stable as the default branch, a push to trunk would cancel the
  # run before it in any workflow that reads the default branch (#405).
  def test_no_workflow_reads_the_repositorys_default_branch
    files = Dir[File.join(ROOT, ".github", "{workflows,actions}", "**", "*.yml")]

    refute_empty files
    files.each { |file| refute_includes File.read(file), "default_branch", file }
  end

  def test_ci_cancels_runs_in_progress_on_branches_only
    assert_equal BRANCHES_AND_NO_TAG, workflow("ci.yml").dig("concurrency", "cancel-in-progress")
  end

  # Every other push to trunk shares one group, so GitHub keeps one run
  # going and one waiting, and a newer push replaces the waiting one.
  # A release commit's run gets a group of its own, named for its
  # commit, so it starts at once and nothing replaces it.
  def test_ci_gives_release_commits_a_group_of_their_own
    group = workflow("ci.yml").dig("concurrency", "group")

    assert_includes group, "${{ github.workflow }}-${{ github.ref }}"
    assert_includes group, "startsWith(github.event.head_commit.message, 'chore: release ')"
    refute_includes group, "chore: pin "
    assert_includes group, "format('-{0}', github.sha)"
  end

  # On trunk, a dispatched run and every attempt after a run's first
  # have a group of their own too, named for the commit: a failed job run
  # again joins its run's group anew, and in trunk's shared group the
  # next push replaced it while it waited (issue 75, run 45292798092).
  def test_ci_gives_trunks_reruns_and_dispatched_runs_a_group_of_their_own
    group = workflow("ci.yml").dig("concurrency", "group")

    assert_includes group, OWN_ON_TRUNK
  end

  # A push runs the full run only on trunk, and on the tag a person
  # pushes to release 1.0.0, which Cutter publishes from that tag's run. A
  # run for every v* tag would run CI again for each release, since Cutter
  # tags those itself with a token whose pushes start workflows. A branch's full run is
  # started on purpose, as the build cop starts its on bisect/
  # branches, and a pull request still gets one.
  def test_ci_runs_on_a_push_to_trunk_or_of_v1_0_0_a_pull_request_and_a_dispatch
    on = workflow("ci.yml").fetch(true)

    assert_equal({ "branches" => ["trunk"], "tags" => ["v1.0.0"] }, on.fetch("push"))
    assert_equal %w[pull_request push workflow_dispatch], on.keys.sort
  end

  def test_fast_tier_cancels_on_branches_only_and_gives_each_trunk_push_a_group
    FAST_TIER.each do |name|
      concurrency = workflow(name).fetch("concurrency")

      assert_equal BRANCHES_ONLY, concurrency.fetch("cancel-in-progress"), name
      assert_includes concurrency.fetch("group"), "github.sha", name
      assert_equal [{ "branches" => ["**"] }, nil], workflow(name).fetch(true).values_at("push", "pull_request"), name
    end
  end

  # The package check is the one check of the tier that loads Fledge as
  # an installed gem.
  def test_fast_tier_runs_the_lint_the_package_check_and_the_unit_tests_on_linux_and_windows
    assert_equal %w[ubuntu-24.04 windows-latest], runners("fast.yml").uniq.sort
    assert_includes commands("fast.yml"), "bundle exec rake lint steep package:check"
    assert_equal 2, commands("fast.yml").count("bundle exec rake test")
  end

  private def runners(name)
    workflow(name).fetch("jobs").values.flat_map { |job| job.dig("strategy", "matrix", "os") || [job.fetch("runs-on")] }
  end

  private def commands(name)
    workflow(name).fetch("jobs").values.flat_map { |job| job.fetch("steps").filter_map { |step| step["run"] } }
  end

  private def workflow(name)
    YAML.load_file(File.join(ROOT, ".github", "workflows", name), aliases: true)
  end
end
