# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "tmpdir"
require_relative "../tasks/ci_plan"

# The commit a run's plan compares with (tasks/plan_base.rb), in a
# repository of the test's own that is its own origin, with a stand-in for
# GitHub's API.
class PlanBaseTest < Minitest::Test
  # Answers the newest release's tag, and no other question.
  class GitHub
    def initialize(latest:) = @latest = latest
    def get(path) = (path == "releases/latest") ? { "tag_name" => @latest } : raise(path)
  end

  def setup
    @dir = Dir.mktmpdir
    git("init", "-q")
    git("config", "user.email", "test@example.com")
    git("config", "user.name", "Test")
    git("remote", "add", "origin", @dir)
    write("examples/hello/main.rb", "puts 1\n")
    commit("before")
    commit("the push", allow_empty: true)
  end

  def teardown = FileUtils.rm_rf(@dir)

  def test_a_push_to_a_branch_is_compared_with_the_commit_before_it
    before = head

    write("examples/hello/main.rb", "puts 2\n")
    commit("one")
    commit("two", allow_empty: true)

    assert_equal before, base(before:)
  end

  # A branch's first push, a dispatch, and a commit the origin no longer
  # has after a force push give nothing to compare with but the parent.
  def test_a_run_with_no_commit_before_its_push_is_compared_with_the_parent
    assert_equal "HEAD~1", base(before: "0" * 40)
    assert_equal "HEAD~1", base(event: "workflow_dispatch", before: "")
    assert_equal "HEAD~1", base(before: "f" * 40)
  end

  # A new tag's push has no commit before it, and the runs of the commits
  # since the last release may have been replaced while they waited, so a
  # tag's run checks what changed since that release: its plan calls for
  # the app an earlier commit changed.
  def test_a_tags_run_is_compared_with_the_last_release
    released = head
    git("tag", "-a", "v0.1.0", "-m", "v0.1.0")
    write("examples/hello/main.rb", "puts 2\n")
    commit("feat: an app")
    commit("chore: release 1.0.0", allow_empty: true)
    from = base(before: "0" * 40, tag: true, latest: "v0.1.0")

    assert_equal released, from
    assert_equal %w[examples/hello], apps_since(from)
    assert_empty apps_since("HEAD~1")
  end

  # Planned from the parent instead, the release would go out with less
  # checked, and nothing would say so.
  def test_a_tags_run_fails_when_the_last_release_cannot_be_fetched
    assert_raises(RuntimeError) { base(before: "0" * 40, tag: true, latest: "v9.9.9") }
  end

  private def base(before:, event: "push", tag: false, latest: nil)
    PlanBase.new(git: method(:git), github: GitHub.new(latest:)).commit(event:, before:, tag:)
  end

  # The apps a run compared with +base+ plans.
  private def apps_since(base)
    CIPlan.new(leg: "linux-x64", base:, inputs: nil, passed: nil, git: method(:git)).apps
  end

  private def head = git("rev-parse", "HEAD").strip

  private def write(path, text)
    FileUtils.mkdir_p(File.dirname(File.join(@dir, path)))
    File.write(File.join(@dir, path), text)
  end

  private def commit(message, allow_empty: false)
    git("add", "-A")
    git("commit", "-q", "-m", message, *("--allow-empty" if allow_empty))
  end

  private def git(*)
    out, error, status = Open3.capture3("git", "-C", @dir, *)
    raise error unless status.success?

    out
  end
end
