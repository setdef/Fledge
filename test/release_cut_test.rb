# frozen_string_literal: true

require_relative "test_helper"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# release-cut.sh's stages, run by bash with stand-ins for git, gh, sleep,
# and tasks/ci_runs.rb that log their arguments: cut.yml's check job
# looks for a trunk commit whose run passed on every job and whose tree
# states a version no tag holds, and its wait job waits for release.yml
# to publish the tag that the tag job pushed. The tag job's own scripts
# are in cut.yml (test/integration/cut_tag_test.rb).
class ReleaseCutTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  SCRIPT = File.join(ROOT, ".github", "scripts", "release-cut.sh")
  COMMIT = "c" * 40

  def test_the_check_stage_takes_the_version_the_commits_tree_states
    log, output, status, outputs = run_stage("check", COMMIT)

    assert_predicate status, :success?, output
    assert_includes log, "ci_runs green #{COMMIT} --every-job"
    assert_equal "commit=#{COMMIT}\nversion=0.18.0\n", outputs
    assert_includes output, "Would release #{COMMIT} as v0.18.0, proven by https://github.com/setdef/Fledge/actions/runs/111."
  end

  def test_the_check_stage_refuses_a_commit_that_is_not_on_trunk
    _, output, status, outputs = run_stage("check", COMMIT, on_trunk: false)

    refute_predicate status, :success?
    assert_includes output, "::error::#{COMMIT} is not on trunk"
    assert_empty outputs
  end

  def test_the_check_stage_refuses_a_version_that_is_tagged_already
    _, output, status, outputs = run_stage("check", COMMIT, tagged: true)

    refute_predicate status, :success?
    assert_includes output, "::error::v0.18.0 is tagged already"
    assert_empty outputs
  end

  def test_the_wait_stage_waits_for_the_run_release_yml_started_for_the_commit
    log, output, status = run_stage("wait", COMMIT, "0.18.0")

    assert_predicate status, :success?, output
    assert_includes log, "gh run list --workflow release.yml --event push --commit #{COMMIT}"
    assert_includes log, "gh run watch 100 --exit-status --interval 60"
    assert_includes output, "Released v0.18.0 from #{COMMIT}."
  end

  # The tag job holds the token, and the wait never pushes or tags.
  def test_the_wait_stage_runs_no_git
    log, output, status = run_stage("wait", COMMIT, "0.18.0")

    assert_predicate status, :success?, output
    refute_match(/^git /, log)
  end

  def test_the_wait_stage_fails_when_release_yml_is_red
    _, output, status = run_stage("wait", COMMIT, "0.18.0", watch_passes: false)

    refute_predicate status, :success?
    assert_includes output, "Red: release.yml on v0.18.0, https://github.com/setdef/Fledge/actions/runs/100"
    assert_includes output, "::error::release.yml on v0.18.0 did not pass"
  end

  def test_the_wait_stage_fails_when_no_run_of_release_yml_starts
    _, output, status = run_stage("wait", COMMIT, "0.18.0", run: "")

    refute_predicate status, :success?
    assert_includes output, "::error::No run of release.yml started for v0.18.0"
  end

  def test_there_is_no_stage_that_tags
    _, output, status = run_stage("tag")

    assert_equal 64, status.exitstatus
    assert_includes output, "no stage tag"
  end

  # Runs STAGE with ARGS in a new folder, and answers what the stand-ins
  # logged, the output, the status, and what the stage wrote to
  # GITHUB_OUTPUT. The commit's tree states 0.18.0, its run is 111, and
  # release.yml's run for it is 100, or +run+.
  private def run_stage(stage, *, on_trunk: true, tagged: false, run: "100", watch_passes: true)
    Dir.mktmpdir do |dir|
      bin = File.join(dir, "bin")
      FileUtils.mkdir_p([bin, File.join(dir, "tasks")])
      log = File.join(dir, "log")
      File.write(File.join(dir, "tasks", "ci_runs.rb"), "File.write(#{log.inspect}, \"ci_runs \#{ARGV.join(' ')}\\n\", mode: 'a')\nputs 111\n")
      stand_in(bin, "git", log, <<~SH)
        case "$*" in
          *merge-base*) exit #{on_trunk ? 0 : 1} ;;
          *"show #{COMMIT}:lib/fledge/version.rb"*) echo '  VERSION = "0.18.0"' ;;
          *"rev-parse --quiet --verify"*) exit #{tagged ? 0 : 1} ;;
        esac
      SH
      stand_in(bin, "gh", log, <<~SH)
        case "$*" in
          "run list"*) echo #{run} ;;
          "run watch"*) exit #{watch_passes ? 0 : 1} ;;
        esac
      SH
      stand_in(bin, "sleep", log, "")
      outputs = File.join(dir, "outputs")
      env = {
        "PATH" => [bin, File.dirname(RbConfig.ruby), ENV.fetch("PATH")].join(File::PATH_SEPARATOR),
        "GITHUB_OUTPUT" => outputs,
        "GITHUB_STEP_SUMMARY" => File.join(dir, "summary"),
      }
      output, status = Open3.capture2e(env, "bash", SCRIPT, stage, *, chdir: dir)
      [File.exist?(log) ? File.read(log) : "", output, status, File.exist?(outputs) ? File.read(outputs) : ""]
    end
  end

  private def stand_in(bin, name, log, answer)
    path = File.join(bin, name)
    File.write(path, "#!/usr/bin/env bash\necho \"#{name} $*\" >> '#{log}'\n#{answer}\n")
    File.chmod(0o755, path)
  end
end
