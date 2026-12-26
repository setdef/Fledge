# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/pre_push"
require "open3"
require "stringio"

# What the pre-push hook does with a push (tasks/pre_push.rb), in a real
# repository of two commits, with a script in the place of bin/check
# that records the arguments it is started with.
class PrePushTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  ZEROS = "0" * 40

  # What stands in for bin/check: appends the arguments it is started
  # with, after the log's path and the exit status it gives, to the log.
  CHECK = <<~RUBY
    log, status = ARGV.shift(2)
    File.write(log, "\#{ARGV.join(' ')}\\n", mode: "a")
    exit status.to_i
  RUBY

  # The repository every test pushes from, made once because making it
  # takes a second, and never left changed by a test.
  Fixture = Struct.new(:dir, :older, :newer) do
    def repo = File.join(dir, "repo")
    def script = File.join(dir, "check.rb")
    def log = File.join(dir, "check.log")
  end

  def self.fixture
    @fixture ||= begin
      dir = Dir.mktmpdir("pre-push")
      Minitest.after_run { FileUtils.rm_rf(dir) }
      File.write(File.join(dir, "check.rb"), CHECK)
      Dir.mkdir(File.join(dir, "repo"))
      git(dir, "-C", "repo", "init", "-q")
      first = commit(dir, "first")
      Fixture.new(dir, first, commit(dir, "second"))
    end
  end

  def self.commit(dir, message)
    File.write(File.join(dir, "repo", "file.txt"), message)
    git(dir, "-C", "repo", "add", "file.txt")
    git(dir, "-C", "repo", "-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "core.hooksPath=#{dir}", "commit", "-q", "-m", message)
    git(dir, "-C", "repo", "rev-parse", "HEAD").strip
  end

  def self.git(dir, *args)
    out, status = Open3.capture2e("git", *args, chdir: dir)
    raise "git #{args.join(' ')}: #{out}" unless status.success?

    out
  end

  def setup
    @fixture = self.class.fixture
    @first = @fixture.older
    @second = @fixture.newer
    @err = StringIO.new
    FileUtils.rm_f(@fixture.log)
  end

  def test_a_push_of_only_tags_and_deletions_runs_no_check
    assert_equal 0, hook(ref("refs/tags/v1", @second, ZEROS), ref("refs/heads/gone", ZEROS, @first, local: "(delete)"))
    refute_path_exists @fixture.log
    assert_empty @err.string
  end

  def test_a_push_onto_a_branch_is_checked_since_the_commit_the_remote_branch_has
    assert_equal 0, hook(ref("refs/heads/trunk", @second, @first))
    assert_equal ["#{@first}\n"], File.readlines(@fixture.log)
  end

  def test_a_branch_the_remote_lacks_is_checked_since_the_checks_own_base
    assert_equal 0, hook(ref("refs/heads/topic", @second, ZEROS))
    assert_equal ["\n"], File.readlines(@fixture.log)
  end

  def test_a_remote_commit_this_clone_has_not_fetched_leaves_the_base_to_the_check
    assert_equal 0, hook(ref("refs/heads/trunk", @second, "1" * 40))
    assert_equal ["\n"], File.readlines(@fixture.log)
  end

  def test_tags_and_deletions_beside_a_branch_do_not_stop_its_check
    assert_equal 0, hook(ref("refs/tags/v1", @second, ZEROS), ref("refs/heads/trunk", @second, @first), ref("refs/heads/gone", ZEROS, @first, local: "(delete)"))
    assert_equal ["#{@first}\n"], File.readlines(@fixture.log)
  end

  def test_refs_onto_one_commit_are_checked_once
    assert_equal 0, hook(ref("refs/heads/trunk", @second, @first), ref("refs/heads/other", @second, @first))
    assert_equal ["#{@first}\n"], File.readlines(@fixture.log)
  end

  def test_refs_onto_two_commits_are_checked_once_each
    assert_equal 0, hook(ref("refs/heads/trunk", @second, @first), ref("refs/heads/other", @second, ZEROS))
    assert_equal ["#{@first}\n", "\n"], File.readlines(@fixture.log)
  end

  def test_a_failed_check_refuses_the_push
    assert_equal 1, hook(ref("refs/heads/trunk", @second, @first), status: 3)
    assert_includes @err.string, "failed, so the push is refused"
  end

  def test_a_push_of_a_commit_that_is_not_checked_out_is_refused_unchecked
    assert_equal 1, hook(ref("refs/heads/trunk", @first, ZEROS))
    assert_includes @err.string, "#{@second} is checked out"
    refute_path_exists @fixture.log
  end

  def test_a_working_tree_with_changes_no_commit_holds_is_refused_unchecked
    untracked = File.join(@fixture.repo, "untracked.txt")
    File.write(untracked, "")
    # A person's setting that hides untracked files from git status must
    # not let them through.
    self.class.git(@fixture.repo, "config", "status.showUntrackedFiles", "no")

    assert_equal 1, hook(ref("refs/heads/trunk", @second, @first))
    assert_includes @err.string, "changes that no commit holds"
    assert_includes @err.string, "?? untracked.txt"
    refute_path_exists @fixture.log
  ensure
    FileUtils.rm_f(untracked)
    self.class.git(@fixture.repo, "config", "--unset", "status.showUntrackedFiles")
  end

  def test_the_check_starts_without_the_variables_git_gives_a_hook
    File.write(@fixture.script, "File.write(ARGV[0], ENV.fetch('GIT_DIR', 'unset'))\n")
    ENV["GIT_DIR"] = File.join(@fixture.repo, ".git")

    assert_equal 0, hook(ref("refs/heads/trunk", @second, @first))
    assert_equal "unset", File.read(@fixture.log)
  ensure
    ENV.delete("GIT_DIR")
    File.write(@fixture.script, CHECK)
  end

  # The line git gives a hook for a ref it pushes.
  private def ref(remote_ref, local_oid, remote_oid, local: "refs/heads/topic")
    "#{local} #{local_oid} #{remote_ref} #{remote_oid}\n"
  end

  private def hook(*lines, status: 0)
    check = [RbConfig.ruby, @fixture.script, @fixture.log, status.to_s]
    PrePush.new(root: @fixture.repo, input: StringIO.new(lines.join), err: @err, check:).run
  end
end
