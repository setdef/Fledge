# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "tmpdir"
require "yaml"
require_relative "../tasks/version_commit"

# How ci.yml's plan job tells that its run proves nothing its parent's run
# did not (tasks/version_commit.rb): Cutter's version commit, whose
# parent's run passed every job. Its plan (tasks/ci_plan.rb) then calls
# for no check, while the jobs that make the release's files still make
# them, since a runtime carries the version in its name.
class WorkflowProvenTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  CI = YAML.load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true)

  def steps = CI.dig("jobs", "plan", "steps")
  def step(id) = steps.find { |each| each["id"] == id }

  def test_a_version_commit_is_proven_only_when_the_task_says_so
    subject = "chore: write v1.2.3 into the version files"

    assert_equal ["true", "42", ["ruby tasks/version_commit.rb proven HEAD"]], output(subject, 0)
    assert_equal ["false", "", ["ruby tasks/version_commit.rb proven HEAD"]], output(subject, 1)
  end

  def test_any_other_commit_asks_nothing
    assert_equal ["false", "", []], output("fix: something", 0)
  end

  # The step's script, as YAML parsed it, with a git that gives +subject+
  # and a ruby that prints a run's ID whatever it is asked, exits
  # +status+, and logs how it was asked.
  private def output(subject, status)
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "bin"))
      File.write(File.join(dir, "bin", "git"), "#!/bin/sh\necho \"$STUB_SUBJECT\"\n")
      File.write(File.join(dir, "bin", "ruby"), "#!/bin/sh\necho \"ruby $*\" >> \"$STUB_LOG\"\necho 42\nexit \"$STUB_EXIT\"\n")
      %w[git ruby].each { |tool| File.chmod(0o755, File.join(dir, "bin", tool)) }
      log = File.join(dir, "log")
      github_output = File.join(dir, "output")
      env = {
"PATH" => "#{File.join(dir, 'bin')}:#{ENV.fetch('PATH')}",
"GITHUB_OUTPUT" => github_output,
"STUB_LOG" => log,
"STUB_EXIT" => status.to_s,
"STUB_SUBJECT" => subject,
}
      out, result = Open3.capture2e(env, "bash", "-e", "-o", "pipefail", "-c", step("proven").fetch("run"))

      assert_predicate result, :success?, out
      written = File.read(github_output)
      [written[/^proven=(.*)$/, 1], written[/^run=(.*)$/, 1], File.exist?(log) ? File.readlines(log, chomp: true) : []]
    end
  end
end
