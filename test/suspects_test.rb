# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "tmpdir"
require_relative "../tasks/step_inputs"
require_relative "../tasks/suspects"
require_relative "../tasks/suspects/report"

# The commits that could have broken a check (tasks/suspects.rb), in a
# repository of the test's own and a shallow clone of it, as a run checks
# one out, with a stand-in for GitHub's API.
class SuspectsTest < Minitest::Test
  # GitHub's answers: trunk's finished +runs+, each with the checks that
  # passed in it, and the number of commits since the last release.
  class GitHub
    def initialize(runs, ahead) = (@runs = runs) && (@ahead = ahead)

    def get(path, **query)
      return { "ahead_by" => @ahead } if path.start_with?("compare/")

      { "workflow_runs" => @runs.select { |run| run.fetch("conclusion") == query.fetch(:status) } }
    end

    def all(path, _key)
      id = path[%r{\Aactions/runs/(\d+)/artifacts\z}, 1]
      @runs.find { |run| run.fetch("id").to_s == id }.fetch("passed").map { |check| { "name" => "passed-#{check}-#{'a' * 24}" } } << { "name" => "runtime-ios" }
    end
  end

  def setup
    @dir = Dir.mktmpdir
    @origin = File.join(@dir, "origin")
    Dir.mkdir(@origin)
    git("init", "-q")
    git("config", "user.email", "test@example.com")
    git("config", "user.name", "Test")
    git("config", "uploadpack.allowAnySHA1InWant", "true")
    @released = commit("the release", "lib/fledge.rb")
    @first = commit("change the library", "lib/fledge/deb.rb")
    @second = commit("change a page", "docs/guide.md")
    @third = commit("change the runtime", "runtime/sources.yml")
  end

  def teardown = FileUtils.rm_rf(@dir)

  def test_a_check_that_passed_in_no_run_since_the_release_has_every_commit_since_that_touches_its_files
    assert_equal ["change the runtime", "change the library"], subjects("integration-x86_64-linux")
    assert_equal ["change the runtime"], subjects("runtime-ios")
  end

  # Another check turned the run of the first commit red.
  def test_a_check_that_passed_in_a_red_run_has_only_the_commits_since_that_runs
    runs = [ran(1, @first, "failure", %w[integration-x86_64-linux])]

    assert_equal ["change the runtime"], subjects("integration-x86_64-linux", runs)
    assert_equal ["change the runtime", "change the library"], subjects("integration-aarch64-linux", runs)
  end

  def test_the_newest_commit_a_check_passed_at_counts_whichever_run_ended_last
    runs = [ran(2, @first, "success", %w[runtime-ios]), ran(1, @third, "failure", %w[runtime-ios])]

    assert_empty subjects("runtime-ios", runs)
  end

  # A fork's pull request can upload an artifact of any name.
  def test_a_pull_requests_run_and_one_of_a_commit_before_the_release_count_for_nothing
    runs = [ran(1, @third, "success", %w[runtime-ios], event: "pull_request"), ran(2, "f" * 40, "success", %w[runtime-ios])]

    assert_equal ["change the runtime"], subjects("runtime-ios", runs)
  end

  # A check's steps are its input too.
  def test_a_commit_that_changes_the_workflow_could_have_broken_any_check
    commit("change a step", StepInputs::WORKFLOW)

    assert_equal ["change a step", "change the runtime"], subjects("runtime-ios")
  end

  def test_the_report_lists_checks_with_the_same_commits_once_and_those_with_none_too
    text = Suspects::Report.new(suspects([ran(1, @third, "failure", %w[runtime-ios])]), checks: %w[runtime-ios integration-x86_64-linux ios-tests], base: @second).to_s

    assert_includes text, "**`runtime-ios`:** none. The runtime the check was given, or the runner, can still be at fault."
    assert_includes text, "**`integration-x86_64-linux`, `ios-tests`**\n\n- `#{short(@third)}` change the runtime\n- `#{short(@first)}` change the library\n\n"
    assert text.end_with?("every commit since the last green run**\n\n- `#{short(@third)}` change the runtime"), text
  end

  def test_a_subject_is_written_as_plain_text
    commit("fix: keep `a*b` <img src=x> [here](x)", "runtime/sources.yml")
    text = Suspects::Report.new(suspects, checks: %w[runtime-ios], base: @third).to_s

    assert_includes text, "fix: keep \\`a\\*b\\` \\<img src=x\\> \\[here\\](x)"
  end

  private def subjects(check, runs = []) = suspects(runs).of(check).map(&:subject)

  # Reads a clone that holds only the newest commit.
  private def suspects(runs = [])
    clone = Dir.mktmpdir("clone", @dir)
    capture("git", "clone", "-q", "--depth=1", "file://#{'/' unless @origin.start_with?('/')}#{@origin}", clone)
    git = -> (*arguments) { capture("git", "-C", clone, *arguments) }
    ahead = git("rev-list", "--count", "#{@released}..HEAD").to_i
    Suspects.new(git:, github: GitHub.new(runs, ahead), inputs: StepInputs.new(root: clone), released: @released)
  end

  private def ran(id, commit, conclusion, passed, event: "push") = { "id" => id, "head_sha" => commit, "conclusion" => conclusion, "event" => event, "passed" => passed }

  private def short(commit) = git("rev-parse", "--short", commit).strip

  # Commits a change to +path+, and answers the commit.
  private def commit(message, path)
    file = File.join(@origin, path)
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, "#{message}\n", mode: "a")
    git("add", "-A")
    git("commit", "-q", "-m", message)
    git("rev-parse", "HEAD").strip
  end

  private def git(*) = capture("git", "-C", @origin, *)

  private def capture(*command)
    out, error, status = Open3.capture3(*command)
    raise error unless status.success?

    out
  end
end
