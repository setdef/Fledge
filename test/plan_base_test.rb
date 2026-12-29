# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "tmpdir"
require_relative "../tasks/ci_plan"

# The commit a run's plan compares with (tasks/plan_base.rb), in a
# repository of the test's own that is its own origin, with a stand-in for
# GitHub's API.
class PlanBaseTest < Minitest::Test
  # GitHub's answers: trunk's green runs (+green+), the releases
  # (+releases+), newest first, and how two commits compare, which the
  # test's repository tells, unless +status+ stands in for it.
  class GitHub
    attr_reader :asked, :compared

    def initialize(dir:, green: [], releases: [], status: nil)
      @dir = dir
      @green = green
      @releases = releases
      @status = status
      @compared = 0
    end

    def list(path) = (@releases if path == "releases")

    def get(path, **query)
      case path
      when "actions/workflows/ci.yml/runs" then (@asked = query) && { "workflow_runs" => @green&.select { |run| [nil, query.fetch(:branch)].include?(run["head_branch"]) } }
      when %r{\Acompare/(.+)\.\.\.(\h+)\z}
        @compared += 1
        { "status" => @status || status(commit($1), $2) }
      end
    end

    private def commit(name) = Open3.capture2("git", "-C", @dir, "rev-parse", "#{name}^{commit}").first.strip

    private def status(first, second)
      return "identical" if first == second
      return "ahead" if before?(first, second)

      before?(second, first) ? "behind" : "diverged"
    end

    private def before?(first, second) = system("git", "-C", @dir, "merge-base", "--is-ancestor", first, second)
  end

  def setup
    @dir = Dir.mktmpdir
    git("init", "-q")
    git("config", "user.email", "test@example.com")
    git("config", "user.name", "Test")
    git("remote", "add", "origin", @dir)
    write("examples/hello/main.rb", "puts 1\n")
    write("CHANGELOG.md", "# Changelog\n\n## [Unreleased]\n\n#{%w[0.3.0 0.2.0 0.2.0-draft 0.1.5 0.1.0].map { |version| "## [#{version}] - 2026-01-01\n" }.join("\n")}")
    commit("before")
    commit("the push", allow_empty: true)
  end

  def teardown = FileUtils.rm_rf(@dir)

  # The fault of issue 406: the first commit's run was replaced by the
  # second's, which was compared with the first and planned nothing.
  def test_what_a_replaced_run_never_checked_is_in_the_next_runs_comparison
    green = head
    change("replaced while it waited")
    commit("the newest push", allow_empty: true)
    base = bases(green: [passed(green)]).compared

    assert_equal green, base.commit
    assert_equal %w[examples/hello], apps_since(base.commit)
    assert_empty apps_since("HEAD~1")
  end

  # GitHub is asked for the green runs alone, so what a red run planned is
  # planned again until a run passes.
  def test_only_trunks_green_runs_are_asked_for
    github = GitHub.new(dir: @dir, green: [passed(parent)])
    PlanBase.new(git: method(:git), github:, branches: %w[trunk], event: "push").compared

    assert_equal({ branch: "trunk", status: "success", per_page: 50 }, github.asked)
  end

  def test_the_newest_green_run_is_compared_with_and_named
    first = head
    commit("two", allow_empty: true)
    second = head
    commit("three", allow_empty: true)

    assert_equal "#{second}, the commit of trunk's newest green run before it, https://example.com/#{second}",
      bases(event: "workflow_dispatch", green: [passed(second), passed(first)]).compared.to_s
  end

  # The build cop runs CI again on older commits, some of them on branches,
  # after newer ones passed, and a run of HEAD's own may have passed too.
  def test_a_green_run_of_this_commit_or_one_after_it_is_passed_over
    green = parent
    here = head
    commit("after", allow_empty: true)
    after = head
    git("checkout", "-q", here)

    assert_equal green, bases(green: [passed(after), passed(here), passed(green)]).compared.commit
  end

  def test_a_green_run_on_another_line_of_history_is_passed_over
    green = parent
    here = head
    git("checkout", "-q", green)
    commit("aside", allow_empty: true)
    aside = head
    git("checkout", "-q", here)

    assert_equal green, bases(green: [passed(aside), passed(green)]).compared.commit
  end

  # A fork's pull request from its own trunk is listed under that branch.
  def test_a_pull_requests_green_run_is_passed_over
    green = parent
    merged = head
    commit("the push", allow_empty: true)

    assert_equal green, bases(green: [passed(merged, event: "pull_request"), passed(green)]).compared.commit
  end

  def test_with_no_green_run_a_run_is_compared_with_the_last_release_and_says_so
    released = release("v0.1.0")
    change("feat: an app")
    commit("the push", allow_empty: true)
    base = bases(releases: [published("v0.1.0")]).compared

    assert_equal "#{released}, the last release, v0.1.0, since none of trunk's newest green runs is of a commit before this one", base.to_s
    assert_equal %w[examples/hello], apps_since(base.commit)
  end

  # The branch begins at a release's commit, so trunk's runs of the commits
  # before it are in its history.
  def test_a_release_branchs_first_run_is_compared_with_trunks_green_run
    green = head
    release("v0.1.0")
    given = { branches: %w[release/0.1 trunk], releases: [published("v0.1.0")] }
    commit("fix: a fix", allow_empty: true)
    fix = head
    git("checkout", "-q", green)
    commit("trunk goes on", allow_empty: true)
    after = head
    git("checkout", "-q", fix)

    assert_equal "#{green}, the commit of trunk's newest green run before it, https://example.com/#{green}", bases(green: [passed(after), passed(green)], **given).compared.to_s
    assert_equal "#{green}, the last release, v0.1.0, since none of release/0.1's or trunk's newest green runs is of a commit before this one",
      bases(green: [passed(after)], **given).compared.to_s
  end

  def test_a_release_branchs_later_run_is_compared_with_its_own_green_run
    first = parent
    second = head
    commit("fix: a fix", allow_empty: true)
    given = { branches: %w[release/0.1 trunk], green: [passed(first), passed(second, branch: "release/0.1")] }

    assert_equal "#{second}, the commit of release/0.1's newest green run before it, https://example.com/#{second}", bases(**given).compared.to_s
  end

  def test_a_tags_run_is_compared_with_the_last_release_whatever_passed_since
    released = release("v0.1.0")
    change("feat: an app")
    green = head
    commit("chore: release 1.0.0", allow_empty: true)
    base = bases(tag: true, releases: [published("v0.1.0")], green: [passed(green)]).compared

    assert_equal "#{released}, the last release, v0.1.0", base.to_s
    assert_equal %w[examples/hello], apps_since(base.commit)
  end

  # 1.0.0's commit is tagged once its run on trunk passed, so that run
  # plans what the tag's will, and nothing is checked first after the tag.
  def test_a_release_commits_run_on_trunk_is_compared_as_its_tags_run_is
    released = release("v0.1.0")
    change("feat: an app")
    given = { releases: [published("v0.1.0")], green: [passed(head)] }
    commit("chore: release 1.0.0", allow_empty: true)

    assert_equal released, bases(**given).compared.commit
    assert_equal bases(tag: true, **given).compared, bases(**given).compared
  end

  # Cutter releases the commit it makes from the run that checks it, and no
  # tag's run comes after.
  def test_the_commit_that_cutter_makes_for_a_release_is_compared_with_the_green_run
    release("v0.1.0")
    green = head
    ["chore: release v0.1.1", "chore: record v0.1.1 in the changelog"].each do |subject|
      commit(subject, allow_empty: true)

      assert_equal green, bases(releases: [published("v0.1.0")], green: [passed(green)]).compared.commit, subject
    end
  end

  def test_a_pull_request_is_compared_with_the_commit_it_merges_into
    bases = bases(event: "pull_request", green: [passed(head)])

    assert_equal "#{parent}, the commit this pull request merges into", bases.compared.to_s
    assert_equal bases.compared, bases.released
  end

  # A second run of a released commit, and one of a commit older than the
  # newest release, would otherwise find nothing new to release.
  def test_the_last_release_is_the_newest_published_one_of_an_earlier_commit
    released = release("v0.1.0")
    commit("two", allow_empty: true)
    release("v0.1.5")
    release("v0.2.0-draft")
    commit("three", allow_empty: true)
    release("v0.2.0")
    here = head
    commit("four", allow_empty: true)
    release("v0.3.0")
    git("checkout", "-q", here)
    releases = [published("v0.3.0"), published("v0.2.0"), published("v0.2.0-draft", "draft" => true), published("v0.1.5", "prerelease" => true), published("v0.1.0")]

    assert_equal "#{released}, the last release, v0.1.0", bases(releases:).released.to_s
  end

  # Hundreds of releases can come after an older version's, and GitHub
  # answers one question for each commit compared.
  def test_no_release_that_the_changelog_lacks_is_compared
    released = release("v0.1.0")
    here = head
    commit("trunk goes on", allow_empty: true)
    later = (4..90).map { |minor| "v0.#{minor}.0".tap { |tag| release(tag) } }
    git("checkout", "-q", here)
    commit("fix: a fix", allow_empty: true)
    github = GitHub.new(dir: @dir, releases: [*later.reverse, "v0.1.0"].map { |tag| published(tag) })

    assert_equal released, PlanBase.new(git: method(:git), github:, branches: %w[trunk], event: "push").released.commit
    assert_equal 1, github.compared
  end

  # The run has the workflow of the push that started it, which may not be in
  # the checkout's history.
  def test_the_commit_whose_workflow_runs_is_fetched_when_it_is_not_the_one_checked_out
    asked = []
    git = lambda do |*arguments|
      asked << arguments.first
      git(*arguments)
    end
    bases = PlanBase.new(git:, github: GitHub.new(dir: @dir), branches: %w[trunk], event: "push")

    assert_equal head, bases.workflow_of(head)
    refute_includes asked, "fetch"
    assert_equal parent, bases.workflow_of(parent)
    assert_includes asked, "fetch"
    assert_raises(PlanBase::Error) { bases.workflow_of("f" * 40) }
  end

  # Planned from anything nearer instead, less would be checked, and
  # nothing would say so.
  def test_an_answer_that_cannot_be_read_fails_the_plan
    answers = {
      "no green run and no release" => {},
      "a run with no commit" => { green: [{ "event" => "push" }] },
      "no runs" => { green: nil },
      "an unknown comparison" => { green: [passed(parent)], status: "sideways" },
      "a run whose commit origin lacks" => { green: [passed("f" * 40)], status: "ahead" },
    }
    answers.each do |answer, given|
      error = assert_raises(PlanBase::Error, answer) { bases(**given).compared }

      assert_includes error.message, "can't tell which commit to compare this run's with"
    end
    assert_raises(PlanBase::Error) { bases.released }
  end

  private def bases(event: "push", tag: false, branches: %w[trunk], **) = PlanBase.new(git: method(:git), github: GitHub.new(dir: @dir, **), branches:, event:, tag:)

  private def passed(commit, event: "push", branch: "trunk") = { "head_sha" => commit, "head_branch" => branch, "event" => event, "html_url" => "https://example.com/#{commit}" }

  private def published(tag, **given) = { "tag_name" => tag, "draft" => false, "prerelease" => false, **given }

  # Changes an app in a commit of its own.
  private def change(message)
    write("examples/hello/main.rb", "puts 2\n")
    commit(message)
  end

  # Tags HEAD as +tag+, and answers its commit.
  private def release(tag)
    git("tag", "-a", tag, "-m", tag)
    head
  end

  # The apps a run compared with +base+ plans.
  private def apps_since(base)
    CIPlan.new(leg: "linux-x64", base:, released: base, version: "", inputs: nil, passed: nil, git: method(:git)).apps
  end

  private def head = git("rev-parse", "HEAD").strip

  private def parent = git("rev-parse", "HEAD~1").strip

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
