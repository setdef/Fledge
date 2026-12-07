# frozen_string_literal: true

require_relative "test_helper"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# release-cut.sh's stages, run by bash with stand-ins for git, gh, and
# tasks/ci_runs.rb that log their arguments: cut.yml tags a trunk commit
# whose run passed on every job and whose tree states a version no tag
# holds, and waits for release.yml to publish it.
class ReleaseCutTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  SCRIPT = File.join(ROOT, ".github", "scripts", "release-cut.sh")
  COMMIT = "c" * 40

  def test_the_check_stage_takes_the_version_the_commits_tree_states
    log, output, status, state = run_stage("check", COMMIT)

    assert_predicate status, :success?, output
    assert_includes log, "ci_runs green #{COMMIT} --every-job"
    assert_equal "commit=#{COMMIT}\nversion=0.18.0\n", state
    assert_includes output, "Would release #{COMMIT} as v0.18.0, proven by https://github.com/setdef/Fledge/actions/runs/111."
  end

  def test_the_check_stage_refuses_a_commit_that_is_not_on_trunk
    _, output, status, state = run_stage("check", COMMIT, on_trunk: false)

    refute_predicate status, :success?
    assert_includes output, "::error::#{COMMIT} is not on trunk"
    assert_empty state
  end

  def test_the_check_stage_refuses_a_version_that_is_tagged_already
    _, output, status, state = run_stage("check", COMMIT, tagged: true)

    refute_predicate status, :success?
    assert_includes output, "::error::v0.18.0 is tagged already"
    assert_empty state
  end

  def test_the_tag_stage_pushes_the_tag_with_the_apps_token_and_waits_for_release_yml
    log, output, status = run_stage("tag", state: "commit=#{COMMIT}\nversion=0.18.0\n")

    assert_predicate status, :success?, output
    assert_includes log, "git -c user.name=github-actions[bot] -c user.email=41898282+github-actions[bot]@users.noreply.github.com " \
      "tag --annotate v0.18.0 --message v0.18.0 #{COMMIT}"
    assert_includes log, "git push --quiet https://x-access-token:token@github.com/setdef/Fledge refs/tags/v0.18.0"
    assert_includes log, "gh run watch 100 --exit-status --interval 60"
    assert_includes output, "Released v0.18.0 from #{COMMIT}."
  end

  # Runs STAGE with ARGS in a new folder whose tmp/release-cut.env holds
  # +state+, and answers what the stand-ins logged, the output, the
  # status, and the state the stage left. The commit's tree states 0.18.0,
  # its run is 111, and release.yml's run for it is 100.
  private def run_stage(stage, *, state: "", on_trunk: true, tagged: false)
    Dir.mktmpdir do |dir|
      bin = File.join(dir, "bin")
      FileUtils.mkdir_p([bin, File.join(dir, "tmp"), File.join(dir, "tasks")])
      File.write(File.join(dir, "tmp", "release-cut.env"), state)
      log = File.join(dir, "log")
      File.write(File.join(dir, "tasks", "ci_runs.rb"), "File.write(#{log.inspect}, \"ci_runs \#{ARGV.join(' ')}\\n\", mode: 'a')\nputs 111\n")
      stand_in(bin, "git", log, <<~SH)
        case "$*" in
          *merge-base*) exit #{on_trunk ? 0 : 1} ;;
          *"show #{COMMIT}:lib/fledge/version.rb"*) echo '  VERSION = "0.18.0"' ;;
          *"rev-parse --quiet --verify"*) exit #{tagged ? 0 : 1} ;;
        esac
      SH
      stand_in(bin, "gh", log, "case \"$*\" in \"run list\"*) echo 100 ;; esac")
      env = {
        "PATH" => [bin, File.dirname(RbConfig.ruby), ENV.fetch("PATH")].join(File::PATH_SEPARATOR),
        "RELEASE_PUSH_TOKEN" => "token",
        "GITHUB_STEP_SUMMARY" => File.join(dir, "summary"),
      }
      output, status = Open3.capture2e(env, "bash", SCRIPT, stage, *, chdir: dir)
      [File.exist?(log) ? File.read(log) : "", output, status, File.read(File.join(dir, "tmp", "release-cut.env"))]
    end
  end

  private def stand_in(bin, name, log, answer)
    path = File.join(bin, name)
    File.write(path, "#!/usr/bin/env bash\necho \"#{name} $*\" >> '#{log}'\n#{answer}\n")
    File.chmod(0o755, path)
  end
end
