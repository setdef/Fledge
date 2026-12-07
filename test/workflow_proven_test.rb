# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "yaml"

# How ci.yml's Changes job tells that a run proves nothing its parent's
# run did not (tasks/version_commit.rb), which the jobs that only check
# the commit read to skip their steps.
class WorkflowProvenTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def changes
    @changes ||= YAML.load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true).fetch("jobs").fetch("changes")
  end

  def step(id)
    changes.fetch("steps").find { |step| step["id"] == id }
  end

  def test_the_job_outputs_what_its_step_says_and_may_read_runs
    assert_equal "${{ steps.proven.outputs.proven }}", changes.dig("outputs", "proven")
    assert_equal "read", changes.dig("permissions", "actions")
    assert_equal 2, changes.fetch("steps").first.dig("with", "fetch-depth")
  end

  # Ruby is installed only for a release commit, which is the only commit
  # the check can pass for.
  def test_ruby_is_installed_only_for_a_release_commit_and_before_the_check
    install = changes.fetch("steps").find { |step| step["uses"].to_s.start_with?("jdx/mise-action@") }

    assert_equal "steps.kind.outputs.release == 'true'", install.fetch("if")
    assert_operator changes.fetch("steps").index(install), :<, changes.fetch("steps").index(step("proven"))
  end

  def test_a_commit_is_proven_only_when_the_task_says_so
    assert_equal "true", output("true", release: "true")
    assert_equal "false", output("false", release: "true")
  end

  def test_a_commit_that_is_no_release_commit_asks_nothing
    assert_equal "false", output("flunk", release: "false")
  end

  # The step's script, as YAML parsed it, with a ruby that answers +answer+
  # to the task, which must be asked for HEAD.
  private def output(answer, release:)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "ruby"), "#!/bin/sh\n[ \"$*\" = \"tasks/version_commit.rb proven HEAD\" ] || exit 2\n[ #{answer} = true ] && { echo 7; exit 0; }\n[ #{answer} = false ] && exit 1\necho asked; exit 3\n")
      File.chmod(0o755, File.join(dir, "ruby"))
      github_output = File.join(dir, "output")
      out, status = Open3.capture2e({ "PATH" => "#{dir}:#{ENV.fetch('PATH')}", "RELEASE" => release, "GITHUB_OUTPUT" => github_output },
        "bash", "-e", "-o", "pipefail", "-c", step("proven").fetch("run"))

      assert_predicate status, :success?, out
      File.read(github_output)[/^proven=(.*)$/, 1]
    end
  end
end
