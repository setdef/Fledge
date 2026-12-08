# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "yaml"
require_relative "support/proven_runs"
require_relative "../tasks/version_commit"

# How ci.yml's Changes job tells that a run proves nothing its parent's
# run did not (tasks/version_commit.rb), which the jobs that only check
# the commit read to skip their steps.
class WorkflowProvenTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  GUARD = ProvenRuns::GUARD

  # The jobs that do work a proven run needs, apart from the ones that
  # upload the release's runtimes: they read no step guard,
  # since Cutter counts a skipped job as one that didn't pass and the
  # release job needs each of them.
  KEPT = %w[changes version release-files release installed gradle-dependencies ruby-spec].freeze

  # The step every job ends with, which runs only when one of the job's
  # steps failed and cancels the rest of the run: not part of what a
  # proven run skips or keeps.
  CANCEL = "Cancel the run's other jobs"

  def jobs
    @jobs ||= YAML.load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true).fetch("jobs").transform_values { |job| without_cancel(job) }
  end

  def without_cancel(job)
    job.key?("steps") ? job.merge("steps" => job.fetch("steps").reject { |step| step["name"] == CANCEL }) : job
  end

  def changes = jobs.fetch("changes")

  # The jobs that upload the runtimes the release publishes, every step of
  # which a proven run keeps.
  def producers
    jobs.select do |_, job|
      Array(job["steps"]).any? { |step| step["uses"].to_s.start_with?("actions/upload-artifact@") && step.dig("with", "name").to_s.start_with?("runtime-") }
    end.keys
  end

  # A job that only checks the commit does nothing on a proven run: it
  # still starts and passes, with every step skipped, on a Linux runner,
  # which leaves the Macs and Windows machines to the jobs that build.
  def test_a_job_that_only_checks_the_commit_skips_every_step_of_a_proven_run
    checks = jobs.keys - KEPT - producers

    refute_empty checks
    checks.each do |id|
      job = jobs.fetch(id)

      assert_includes Array(job["needs"]), "changes", id
      assert_match(/\A(\$\{\{ needs\.changes\.outputs\.proven == 'true' && 'ubuntu-24\.04' \|\| .+ \}\}|ubuntu-(24\.04|latest))\z/, job.fetch("runs-on"), id)
      Array(job["steps"]).each { |step| assert_match(/\A#{Regexp.escape(GUARD)}( && \(.*\))?\z/, step["if"].to_s, "#{id}: #{step['name'] || step['uses']}") }
    end
  end

  def step(id)
    changes.fetch("steps").find { |step| step["id"] == id }
  end

  # ruby/spec's jobs check what a release's runtimes hold, which a proven
  # run rebuilds and the parent's run checked, so they do as the others
  # that only check do, by the input the calling run passes.
  def test_the_ruby_spec_jobs_skip_every_step_of_a_proven_run
    workflow = YAML.load_file(File.join(ROOT, ".github/workflows/ruby-spec.yml"), aliases: true)
    guard = "inputs.proven != true"

    assert_equal "${{ needs.changes.outputs.proven == 'true' }}", jobs.fetch("ruby-spec").dig("with", "proven")
    assert_equal false, workflow.dig(true, "workflow_call", "inputs", "proven", "default")
    %w[specs ios android].each do |id|
      job = without_cancel(workflow.fetch("jobs").fetch(id))

      assert_match(/\A\$\{\{ inputs\.proven && 'ubuntu-24\.04' \|\| .+ \}\}\z|\Aubuntu-24\.04\z/, job.fetch("runs-on"), id)
      job.fetch("steps").each { |step| assert_match(/\A#{Regexp.escape(guard)}( && \(.*\))?\z/, step["if"].to_s, "#{id}: #{label(step)}") }
    end
  end

  # The jobs that build a runtime start at once and keep every step, since
  # a runtime carries the version in its name and its notices.
  RUNTIMES = /\Aruntime/

  def label(step) = step["name"] || step["uses"].to_s.sub(/@.*/, "@")

  def test_a_job_that_builds_a_runtime_does_every_step_and_waits_for_nothing_of_the_run
    ids = producers.grep(RUNTIMES)

    refute_empty ids
    ids.each do |id|
      refute_includes Array(jobs.fetch(id)["needs"]), "changes", id
      jobs.fetch(id).fetch("steps").each { |step| refute_includes step["if"].to_s, "proven", "#{id}: #{label(step)}" }
    end
  end

  def test_the_job_outputs_what_its_step_says_and_may_read_runs
    assert_equal "${{ steps.proven.outputs.proven }}", changes.dig("outputs", "proven")
    assert_equal "write", changes.dig("permissions", "actions")
    assert_equal 2, changes.fetch("steps").first.dig("with", "fetch-depth")
  end

  # Ruby is installed only for a release commit, which is the only commit
  # the check can pass for.
  def test_ruby_is_installed_only_for_a_release_commit_and_before_the_check
    install = changes.fetch("steps").find { |step| step["uses"].to_s.start_with?("jdx/mise-action@") }

    assert_equal "steps.kind.outputs.release == 'true'", install.fetch("if")
    assert_operator changes.fetch("steps").index(install), :<, changes.fetch("steps").index(step("proven"))
  end

  # Where a step that cannot say leaves `proven` unset, every job does all its work.
  def test_a_failure_to_tell_leaves_the_run_whole_and_fails_no_job
    install = changes.fetch("steps").find { |step| step["uses"].to_s.start_with?("jdx/mise-action@") }

    assert install.fetch("continue-on-error")
    assert step("proven").fetch("continue-on-error")
    assert_operator step("proven").fetch("timeout-minutes"), :>, VersionCommit::WAIT / 60
  end

  # The stand-ins for +ruby+, +bundle+, and +git+ that log what they are
  # asked to $STUB_LOG, and for .github/scripts/alpine-packages.sh, made
  # once for all the tests, since a new executable is slow to start.
  def self.stand_ins
    @stand_ins ||= Dir.mktmpdir.tap do |dir|
      FileUtils.mkdir_p(File.join(dir, "bin"))
      %w[ruby bundle git].each do |tool|
        File.write(File.join(dir, "bin", tool), "#!/bin/sh\necho \"#{tool} $*\" >> \"$STUB_LOG\"\nexit \"${STUB_EXIT:-0}\"\n")
        File.chmod(0o755, File.join(dir, "bin", tool))
      end
      File.write(File.join(dir, "alpine-packages.sh"), "#!/bin/sh\n")
      File.chmod(0o755, File.join(dir, "alpine-packages.sh"))
      Minitest.after_run { FileUtils.rm_rf(dir) }
    end
  end

  def test_a_commit_is_proven_only_when_the_task_says_so
    assert_equal "true", output(0, release: "true")
    assert_equal "false", output(1, release: "true")
  end

  def test_a_commit_that_is_no_release_commit_asks_nothing
    assert_equal "false", output(0, release: "false")
  end

  # The step's script, as YAML parsed it, with a ruby that exits +status+
  # for the task and logs how it was asked, which must be for HEAD.
  private def output(status, release:)
    Dir.mktmpdir do |dir|
      github_output = File.join(dir, "output")
      log = File.join(dir, "log")
      out, result = Open3.capture2e({
"PATH" => "#{File.join(self.class.stand_ins, 'bin')}:#{ENV.fetch('PATH')}",
"RELEASE" => release,
"GITHUB_OUTPUT" => github_output,
"STUB_LOG" => log,
"STUB_EXIT" => status.to_s,
}, "bash", "-e", "-o", "pipefail", "-c", step("proven").fetch("run"))

      assert_predicate result, :success?, out
      assert_equal((release == "true") ? ["ruby tasks/version_commit.rb proven HEAD"] : [], File.exist?(log) ? File.readlines(log, chomp: true) : [])
      File.read(github_output)[/^proven=(.*)$/, 1]
    end
  end
end
