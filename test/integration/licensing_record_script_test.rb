# frozen_string_literal: true

require_relative "../test_helper"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require "yaml"

# licensing-record.sh, run by licensing-record.yml's step as YAML parses
# it, as GitHub's bash runs a step, in a clone of a repository of its own
# whose tasks/licensing_page.rb is a stand-in that writes the page from
# runtime/audited.yml: once a run of ci.yml on trunk passed, it pushes the
# record that run wrote, and the page written from it, to trunk when they
# differ from the tip's, and never a record older than the tip's.
class LicensingRecordScriptTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SCRIPT = File.join(ROOT, ".github", "scripts", "licensing-record.sh")
  STEP = YAML.safe_load_file(File.join(ROOT, ".github", "workflows", "licensing-record.yml")).dig("jobs", "record", "steps").last.fetch("run")
  FILES = %w[docs/reference/licensing.md runtime/audited.yml].freeze

  # No settings of the computer's, such as hooks or signing, reach git.
  GIT_ENV = {
    "GIT_CONFIG_GLOBAL" => File::NULL,
    "GIT_CONFIG_SYSTEM" => File::NULL,
    "GIT_AUTHOR_NAME" => "t",
    "GIT_AUTHOR_EMAIL" => "t@example.com",
    "GIT_COMMITTER_NAME" => "t",
    "GIT_COMMITTER_EMAIL" => "t@example.com",
  }.freeze

  # The stand-in for the page's generator: the page says what the record
  # holds.
  GENERATOR = <<~RUBY
    record = File.read("runtime/audited.yml")
    File.write("docs/reference/licensing.md", "page of \#{record}")
  RUBY

  def test_a_record_that_differs_from_the_tips_is_pushed_with_its_page_in_a_commit_of_its_own
    in_repository do |repo|
      ran = repo.commit("fix: something")
      tip = repo.commit("feat: something later")

      output, status = repo.record("new\n", ran)

      assert_predicate status, :success?, output
      pushed = repo.trunk
      assert_equal tip, repo.git("rev-parse", "#{pushed}^").strip
      assert_equal FILES, repo.git("diff", "--name-only", tip, pushed).lines(chomp: true).sort
      assert_equal "new\n", repo.git("show", "#{pushed}:runtime/audited.yml")
      assert_equal "page of new\n", repo.git("show", "#{pushed}:docs/reference/licensing.md")
      message = repo.git("log", "-1", "--format=%B", pushed)
      assert_match(/\Adocs\(licensing\): /, message)
      assert_equal "#{ran}\n", repo.trailer(pushed, "Audited-commit")
      refute_includes message, "Provenance"
      assert_includes message, "https://github.com/setdef/Fledge/actions/runs/42"
    end
  end

  def test_a_record_the_tip_holds_already_pushes_nothing
    in_repository do |repo|
      ran = repo.commit("fix: something")
      tip = repo.trunk

      output, status = repo.record("old\n", ran)

      assert_predicate status, :success?, output
      assert_equal tip, repo.trunk
      assert_includes output, "holds the licensing record"
    end
  end

  # The script takes the record's commit from git log's output itself,
  # with no reader between: head -n 1 there could close its end while git
  # still wrote, and pipefail ended the step on git's SIGPIPE (status
  # 141), now and then. A head on PATH that closes its end at once and
  # prints nothing makes any such reader's effect certain.
  def test_the_records_commit_is_read_with_no_reader_that_stops_early
    in_repository do |repo|
      older = repo.commit("fix: something")
      newer = repo.commit("fix: something later")
      repo.record("newer\n", newer)
      eager = File.join(repo.dir, "eager")
      FileUtils.mkdir_p(eager)
      File.write(File.join(eager, "head"), "#!/bin/sh\nexec 0<&-\nsleep 1\n")
      File.chmod(0o755, File.join(eager, "head"))

      output, status = repo.record("older\n", older, path: [eager])

      assert_predicate status, :success?, output
      assert_includes output, "comes from #{newer}"
    end
  end

  # Runs end out of order, as one attempted again does: the record of a
  # run of an older commit than the one trunk's record came from would
  # undo the newer.
  def test_a_record_from_an_older_commit_than_the_tips_record_is_left_out
    in_repository do |repo|
      older = repo.commit("fix: something")
      newer = repo.commit("fix: something later")
      repo.record("newer\n", newer)
      tip = repo.trunk

      output, status = repo.record("older\n", older)

      assert_predicate status, :success?, output
      assert_equal tip, repo.trunk
      assert_includes output, "comes from #{newer}"
    end
  end

  def test_a_record_from_the_commit_the_tips_record_came_from_or_a_later_one_is_written
    in_repository do |repo|
      first = repo.commit("fix: something")
      repo.record("first\n", first)
      later = repo.commit("fix: something later")

      output, status = repo.record("later\n", later)

      assert_predicate status, :success?, output
      assert_equal "later\n", repo.git("show", "#{repo.trunk}:runtime/audited.yml")
    end
  end

  # A repository whose trunk holds the record "old\n" and its page, a
  # bare origin, and a clone that checks out trunk as the workflow does.
  class Repository
    attr_reader :dir

    def initialize(dir)
      @dir = dir
      @origin = File.join(dir, "origin.git")
      @work = File.join(dir, "work")
      @clone = File.join(dir, "clone")
      run("git", "init", "--quiet", "--bare", "--initial-branch=trunk", @origin)
      run("git", "clone", "--quiet", @origin, @work)
      FileUtils.mkdir_p(%w[tasks runtime docs/reference].map { |path| File.join(@work, path) })
      File.write(File.join(@work, "tasks", "licensing_page.rb"), GENERATOR)
      File.write(File.join(@work, "runtime", "audited.yml"), "old\n")
      File.write(File.join(@work, "docs", "reference", "licensing.md"), "page of old\n")
      commit("chore: start")
      run("git", "clone", "--quiet", @origin, @clone)
    end

    # Commits a change to a file of its own on trunk, pushes it, and
    # answers the commit.
    def commit(subject)
      File.write(File.join(@work, "changes.txt"), "#{subject}\n", mode: "a")
      git_in(@work, "add", "--all")
      git_in(@work, "commit", "--quiet", "--message", subject)
      git_in(@work, "push", "--quiet", "origin", "HEAD:trunk")
      git_in(@work, "rev-parse", "HEAD").strip
    end

    # Runs the step in the clone, with the script beside it where the
    # checkout would hold it, for run 42 of +commit+, whose record is
    # +record+, downloaded where the step looks; and answers its output
    # and status.
    def record(record, commit, path: [])
      temp = File.join(dir, "runner")
      FileUtils.mkdir_p([File.join(temp, "licensing-record"), File.join(@clone, ".github", "scripts")])
      File.write(File.join(temp, "licensing-record", "audited.yml"), record)
      FileUtils.cp(SCRIPT, File.join(@clone, ".github", "scripts"))
      File.write(File.join(temp, "step.sh"), STEP)
      env = GIT_ENV.merge("PATH" => [*path, File.dirname(RbConfig.ruby), ENV.fetch("PATH")].join(File::PATH_SEPARATOR), "GITHUB_STEP_SUMMARY" => File.join(dir, "summary"),
        "RUNNER_TEMP" => temp, "RUN" => "42", "COMMIT" => commit)
      output, status = Open3.capture2e(env, "bash", "--noprofile", "--norc", "-eo", "pipefail", File.join(temp, "step.sh"), chdir: @clone)
      git_in(@work, "pull", "--quiet", "--ff-only", "origin", "trunk")
      [output, status]
    end

    def trunk = git("rev-parse", "trunk").strip

    def trailer(commit, key) = git("log", "-1", "--format=%(trailers:key=#{key},valueonly)", commit).sub(/\n+\z/, "\n")

    # git in the origin.
    def git(*) = git_in(@origin, *)

    private def git_in(dir, *) = run("git", "-C", dir, *)

    private def run(*command)
      output, status = Open3.capture2e(GIT_ENV, *command)
      raise "#{command.join(' ')} failed: #{output}" unless status.success?

      output
    end
  end

  private def in_repository
    Dir.mktmpdir { |dir| yield Repository.new(dir) }
  end
end
