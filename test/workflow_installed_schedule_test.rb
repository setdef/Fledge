# frozen_string_literal: true

require_relative "test_helper"
require "fileutils"
require "open3"
require "tmpdir"
require "yaml"

# installed.yml's daily run checks the newest release once: it does the
# work when no earlier run passed that release, and on Sundays whatever
# the earlier runs found, since only the world around a release (the
# runners, RubyGems.org, Bundler) can change what a check of it finds. A
# tag given by hand or by a caller is always checked.
class WorkflowInstalledScheduleTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  WORKFLOW = YAML.load_file(File.join(ROOT, ".github/workflows/installed.yml"), aliases: true)

  def test_a_given_tag_is_always_checked
    assert_equal ["v0.18.0", "true"], plan(given: "v0.18.0", event: "workflow_dispatch", weekday: "3", passed: ["v0.18.0"])
  end

  def test_the_newest_release_is_checked_on_a_weekday_when_no_run_has_passed_it
    assert_equal ["v0.18.0", "true"], plan(event: "schedule", weekday: "3", passed: ["v0.17.0"])
  end

  def test_the_newest_release_is_left_on_a_weekday_once_a_run_has_passed_it
    assert_equal ["v0.18.0", "false"], plan(event: "schedule", weekday: "3", passed: ["v0.18.0"])
  end

  def test_the_newest_release_is_checked_again_on_sundays
    assert_equal ["v0.18.0", "true"], plan(event: "schedule", weekday: "7", passed: ["v0.18.0"])
  end

  def test_every_other_job_runs_only_when_the_tag_job_says_to
    WORKFLOW.fetch("jobs").except("tag").each do |name, job|
      assert_includes job.fetch("if"), "needs.tag.outputs.run == 'true'", name
      assert_includes Array(job.fetch("needs")), "tag", name
    end
  end

  # The job a later run looks for by name, which passes only when every
  # check passed.
  def test_a_run_that_passed_says_which_tag_in_a_job_of_its_own
    passed = WORKFLOW.dig("jobs", "passed")

    assert_equal "Installed ${{ needs.tag.outputs.tag }}", passed.fetch("name")
    assert_equal (WORKFLOW.fetch("jobs").keys - %w[passed]).sort, Array(passed.fetch("needs")).sort
  end

  def test_the_tag_job_may_read_the_workflows_runs
    assert_equal "read", WORKFLOW.dig("jobs", "tag", "permissions", "actions")
  end

  private def tag_step = WORKFLOW.dig("jobs", "tag", "steps").find { |step| step["id"] == "tag" }

  # The tag step's script, as YAML parsed it, with a gh that answers the
  # newest release as v0.18.0 and lists one passed run for each tag in
  # +passed+; returns the tag and whether to run that it writes.
  private def plan(event:, weekday:, passed:, given: "")
    Dir.mktmpdir do |dir|
      gh = File.join(dir, "gh")
      runs = passed.each_index.map { |index| 100 + index }
      jobs = passed.each_with_index.map { |tag, index| "  *runs/#{100 + index}/jobs*) echo 'Installed #{tag}' ;;\n" }.join
      File.write(gh, "#!/usr/bin/env bash\ncase \"$*\" in\n  \"release view\"*) echo v0.18.0 ;;\n" \
        "  \"run list\"*) printf '%s\\n' #{runs.join(' ')} ;;\n#{jobs}  *) exit 1 ;;\nesac\n")
      FileUtils.chmod(0o755, gh)
      output = File.join(dir, "output")
      env = {
        "PATH" => "#{dir}:#{ENV.fetch('PATH')}",
        "GITHUB_EVENT_NAME" => event,
        "GIVEN" => given,
        "WEEKDAY" => weekday,
        "GITHUB_OUTPUT" => output,
        "GITHUB_REPOSITORY" => "setdef/Fledge",
      }
      out, status = Open3.capture2e(env, "bash", "-e", "-o", "pipefail", "-c", tag_step.fetch("run"))
      assert status.success?, out
      written = File.read(output)
      [written[/^tag=(\S+)$/, 1], written[/^run=(\w+)$/, 1]]
    end
  end
end
