# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "tmpdir"
require "yaml"

# A commit that moves the Ruby Fledge releases with (a url of
# runtime/sources.yml that names a snapshot of Ruby's master, a
# RubyInstaller head build, or a release from ruby-lang.org) runs
# ruby/spec on every platform, as a release commit does: ci.yml's Changes
# job says so in its output ruby_moved, from the commits the push brought.
class WorkflowRubyMoveTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  CI = YAML.load_file(File.join(ROOT, ".github/workflows/ci.yml"), aliases: true)

  SOURCES = <<~YAML
    # A comment that names snapshot-master.tar.gz.
    ruby-build:
      ruby:
        url: https://github.com/setdef/Fledge/releases/download/inputs-ruby-master-20261130-9edafa91ca/snapshot-master.tar.gz
    zlib:
      url: https://zlib.net/zlib-1.3.1.tar.gz
  YAML

  def test_a_new_snapshot_of_rubys_master_moves_ruby
    assert_equal "true", moved { |sources| sources.sub("20261130-9edafa91ca", "20261207-0123456789") }
  end

  def test_a_ruby_release_from_ruby_lang_org_moves_ruby
    assert_equal "true", moved { |sources| sources.sub(%r{https://github\.com/\S+}, "https://cache.ruby-lang.org/pub/ruby/4.1/ruby-4.1.0.tar.gz") }
  end

  def test_another_pin_or_a_comment_moves_nothing
    assert_equal "false", moved { |sources| sources.sub("1.3.1", "1.3.2").sub("A comment", "Another comment") }
  end

  def test_a_pull_request_moves_nothing
    assert_equal "false", moved(event: "pull_request") { |sources| sources.sub("20261130-9edafa91ca", "20261207-0123456789") }
  end

  def test_the_push_is_compared_from_the_commit_before_it_so_a_batch_counts_every_commit
    assert_equal "${{ github.event.before }}", ruby_step.dig("env", "BEFORE")
  end

  def test_ruby_spec_runs_on_every_platform_on_a_release_commit_or_a_ruby_move
    assert_equal "${{ needs.changes.outputs.release == 'true' || needs.changes.outputs.ruby_moved == 'true' }}",
      CI.dig("jobs", "ruby-spec", "with", "full")
    assert_equal "${{ steps.ruby.outputs.ruby_moved }}", CI.dig("jobs", "changes", "outputs", "ruby_moved")
  end

  private def ruby_step = CI.dig("jobs", "changes", "steps").find { |step| step["id"] == "ruby" }

  # The step's script, as YAML parsed it, run in a repository whose last
  # commit changes runtime/sources.yml as the block does; returns the
  # ruby_moved it writes.
  private def moved(event: "push")
    Dir.mktmpdir do |dir|
      git = -> (*args) { Open3.capture2e("git", "-C", dir, *args).tap { |out, status| raise out unless status.success? } }
      git.call("init", "-q")
      git.call("config", "user.email", "test@example.com")
      git.call("config", "user.name", "Test")
      FileUtils.mkdir_p(File.join(dir, "runtime"))
      File.write(File.join(dir, "runtime/sources.yml"), SOURCES)
      git.call("add", ".")
      git.call("commit", "-q", "-m", "before")
      File.write(File.join(dir, "runtime/sources.yml"), yield(SOURCES))
      git.call("commit", "-q", "-am", "after")
      output = File.join(dir, "output")
      env = { "GITHUB_EVENT_NAME" => event, "BEFORE" => "", "GITHUB_OUTPUT" => output }
      out, status = Open3.capture2e(env, "bash", "-e", "-o", "pipefail", "-c", ruby_step.fetch("run"), chdir: dir)
      assert status.success?, out
      File.read(output)[/^ruby_moved=(\w+)$/, 1]
    end
  end
end
