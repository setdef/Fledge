# frozen_string_literal: true

require_relative "test_helper"
require "fileutils"
require "open3"
require "tmpdir"

# release-cut.sh's stages after the release commit, run by bash with
# stand-ins for git, bundle, and gh that log their arguments. Before a
# release's tag exists, installed.yml installs the pin commit the tag
# will name, with the runtimes the release commit's CI run built: the
# Fledge, commands, and runtimes the release publishes.
class ReleaseCutTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  SCRIPT = File.join(ROOT, ".github", "scripts", "release-cut.sh")
  PIN = "b" * 40
  COMMIT = "c" * 40
  RELEASE = "a" * 40

  def test_the_pin_stage_runs_installed_yml_on_the_pin_commit_with_the_release_commits_runtimes
    log, output, status = run_stage("pin", "commit=#{COMMIT}\nversion=0.18.0\nrelease=#{RELEASE}\nci=111\n")

    assert_predicate status, :success?, output
    assert_includes log, "gh workflow run installed.yml --ref release-next -f tag=v0.18.0 -f commit=#{PIN} -f runtimes=111"
    assert_includes log, "gh run watch 200 --exit-status --interval 60", "the pin stage does not wait for installed.yml"
  end

  def test_the_wait_stage_waits_for_the_release_commits_ci_alone
    log, output, status = run_stage("wait", "ci=111\n")

    assert_predicate status, :success?, output
    assert_equal ["gh run watch 111 --exit-status --interval 60"], log.lines.map(&:strip).grep(/\Agh run watch/)
  end

  # Runs STAGE in a new folder whose tmp/release-cut.env holds
  # STATE, and answers what the stand-ins logged, the output, and the
  # status. gh run list answers run 200 for installed.yml and 100 for
  # any other workflow.
  private def run_stage(stage, state)
    Dir.mktmpdir do |dir|
      bin = File.join(dir, "bin")
      FileUtils.mkdir_p([bin, File.join(dir, "tmp")])
      File.write(File.join(dir, "tmp", "release-cut.env"), state)
      log = File.join(dir, "log")
      stand_in(bin, "git", log, "case \"$*\" in *rev-parse*) echo #{PIN} ;; esac")
      stand_in(bin, "bundle", log, "")
      stand_in(bin, "gh", log, "case \"$*\" in \"run list --workflow installed.yml\"*) echo 200 ;; \"run list\"*) echo 100 ;; esac")
      env = { "PATH" => [bin, ENV.fetch("PATH")].join(File::PATH_SEPARATOR), "RELEASE_PUSH_TOKEN" => "token", "GITHUB_STEP_SUMMARY" => File.join(dir, "summary") }
      output, status = Open3.capture2e(env, "bash", SCRIPT, stage, chdir: dir)
      [File.exist?(log) ? File.read(log) : "", output, status]
    end
  end

  private def stand_in(bin, name, log, answer)
    path = File.join(bin, name)
    File.write(path, "#!/usr/bin/env bash\necho \"#{name} $*\" >> '#{log}'\n#{answer}\n")
    File.chmod(0o755, path)
  end
end
