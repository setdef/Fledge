# frozen_string_literal: true

require_relative "test_helper"
require "yaml"

# ruby-master.yml builds runtimes from the day's snapshot of Ruby's
# master and reports to one issue. Each build records its result for
# the report instead of failing its job, so a build that recorded
# nothing, or a job the report does not know, would pass unseen; these
# keep the two lists one.
class WorkflowRubyMasterTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def workflow
    @workflow ||= YAML.load_file(File.join(ROOT, ".github", "workflows", "ruby-master.yml"), aliases: true)
  end

  # Each job that builds, by the name it records, with its steps.
  def builds
    workflow.fetch("jobs").values.select { |job| job.dig("strategy", "matrix", "include") }.flat_map do |job|
      job.dig("strategy", "matrix", "include").map { |entry| [job.fetch("name").sub("${{ matrix.platform }}", entry.fetch("platform")), job.fetch("steps")] }
    end
  end

  # Every name a build job records, for each platform, as
  # ruby-master-result.sh is called with it.
  def recorded
    workflow.fetch("jobs").values.select { |job| job.dig("strategy", "matrix", "include") }.flat_map do |job|
      record = job.fetch("steps").find { |step| step["run"].to_s.include?("ruby-master-result.sh") }
      job.dig("strategy", "matrix", "include").flat_map do |entry|
        record.fetch("run").scan(/ruby-master-result\.sh "([^"]+)"/).flatten.map { |name| name.sub("${{ matrix.platform }}", entry.fetch("platform")) }
      end
    end
  end

  def test_the_report_counts_every_result_a_job_records
    report = workflow.dig("jobs", "report", "steps").find { |step| step["run"].to_s.include?("ruby-master-report.sh") }
    named = report.fetch("run").scan(/"([^"]+)"/).flatten

    assert_includes recorded, "Parity (aarch64-linux-musl)"
    assert_equal recorded.sort, named.sort
    building = workflow.fetch("jobs").select { |_id, job| job.dig("strategy", "matrix", "include") }.keys
    assert_equal building.sort, (workflow.dig("jobs", "report", "needs") - ["snapshot"]).sort
  end

  def test_each_build_takes_the_snapshots_pins_records_its_outcome_and_keeps_it
    builds.each do |name, steps|
      take = steps.index { |step| step["run"].to_s.include?("cp tmp/ruby-master/sources.yml tmp/ruby-master/licenses.yml runtime/") }
      build = steps.index { |step| step["id"] == "build" }
      record = steps.find { |step| step["run"].to_s.include?("ruby-master-result.sh") }

      assert take && build && take < build, "#{name} builds before it takes the snapshot's pins"
      assert_equal "always()", record["if"], name
      assert_includes record["run"], '"${{ steps.build.outcome }}"', name
      record["run"].scan(/steps\.(\w+)\.outcome/).flatten.each do |id|
        assert steps.find { |step| step["id"] == id }&.fetch("continue-on-error", false), "#{name}: #{id} fails its job instead of recording its outcome"
      end
      assert steps.any? { |step| step.dig("with", "name").to_s.start_with?("result-") && step["if"] == "always()" }, "#{name} keeps no result"
    end
  end

  # A night in which every job passed keeps its snapshot and commits the
  # pins that name it: the one job that can write to the repository, only
  # on trunk, and only after the report says nothing failed.
  def test_a_passing_night_on_trunk_commits_the_snapshot_it_tested
    jobs = workflow.fetch("jobs")
    land = jobs.fetch("land")

    assert_equal %w[report snapshot], land.fetch("needs").sort
    assert_equal "needs.report.outputs.passed == 'true' && github.ref == 'refs/heads/trunk'", land.fetch("if")
    assert_equal({ "contents" => "write" }, land.fetch("permissions"))
    assert_equal "${{ steps.report.outputs.passed }}", jobs.dig("report", "outputs", "passed")
    assert_equal "${{ steps.snapshot.outputs.sha256 }}", jobs.dig("snapshot", "outputs", "sha256")
    assert_equal "trunk", land.fetch("steps").first.dig("with", "ref")
    commit = land.fetch("steps").find { |step| step["run"] == ".github/scripts/ruby-master-land.sh" }
    assert_equal %w[DATE GH_TOKEN REVISION SHA256], commit.fetch("env").keys.sort
    downloads = land.fetch("steps").select { |step| step["uses"].to_s.start_with?("actions/download-artifact@") }
    assert_equal [{ "name" => "ruby-master", "path" => "tmp/ruby-master" }], downloads.map { |step| step.fetch("with") }
    others = jobs.except("land").values.filter_map { |job| job.dig("permissions", "contents") }

    assert_equal ["read"], others.uniq
  end

  # The commit is the repository activity a schedule needs, so the
  # workflow has no keepalive job (test/workflow_keepalive_test.rb).
  def test_the_workflow_asks_nobody_to_keep_it_enabled
    refute_includes workflow.fetch("jobs").keys, "keepalive"
  end
end
