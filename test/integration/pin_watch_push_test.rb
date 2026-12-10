# frozen_string_literal: true

require_relative "../test_helper"
require "open3"
require "yaml"

# pin-watch.yml's push job, its scripts run as the runner runs them, on a
# real clone of a real origin, with the moves the watch handed on as a git
# bundle and the commit they were made on. GitHub's URL for the
# repository leads to the origin for a fetch, and nowhere for a push;
# only the URL that carries the token leads to the origin for a push. So
# a move reaches trunk only through the App's token.
class PinWatchPushTest < Minitest::Test
  WORKFLOW = File.expand_path("../../.github/workflows/pin-watch.yml", __dir__)
  REPOSITORY = "https://github.com/setdef/Fledge"

  GIT_ENV = {
    "GIT_CONFIG_GLOBAL" => File::NULL,
    "GIT_CONFIG_SYSTEM" => File::NULL,
    "GIT_AUTHOR_NAME" => "t",
    "GIT_AUTHOR_EMAIL" => "t@example.com",
    "GIT_COMMITTER_NAME" => "t",
    "GIT_COMMITTER_EMAIL" => "t@example.com",
  }.freeze

  def setup
    @dir = Dir.mktmpdir("pin-watch-push")
    @origin = File.join(@dir, "origin.git")
    @moves = File.join(@dir, "pin-moves")
    git(@dir, "init", "--quiet", "--bare", "--initial-branch=trunk", @origin)
    @author = clone("author")
    commit(@author, "base", "runtime/pins.txt" => "libffi 1\n")
    git(@author, "push", "--quiet", "origin", "HEAD:trunk")
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def test_the_moves_land_on_trunk_through_the_apps_token
    hand_on(commit(@author, "chore: move libffi to 2", "runtime/pins.txt" => "libffi 2\n"))

    out, status = push

    assert_predicate status, :success?, out
    assert_equal ["chore: move libffi to 2", "base"], trunk
    assert_equal git(@author, "rev-parse", "HEAD").strip, git(@dir, "--git-dir", @origin, "rev-parse", "trunk").strip
  end

  def test_moves_on_a_trunk_that_moved_since_are_rebased_onto_its_tip
    hand_on(commit(@author, "chore: move libffi to 2", "runtime/pins.txt" => "libffi 2\n"))
    other = clone("other")
    commit(other, "docs: say more", "README.md" => "more\n")
    git(other, "push", "--quiet", "origin", "HEAD:trunk")

    out, status = push

    assert_predicate status, :success?, out
    assert_equal ["chore: move libffi to 2", "docs: say more", "base"], trunk
    assert_equal "libffi 2\n", git(@dir, "--git-dir", @origin, "show", "trunk:runtime/pins.txt")
  end

  def test_moves_that_conflict_with_what_trunk_took_since_fail_and_trunk_keeps_its_tip
    hand_on(commit(@author, "chore: move libffi to 2", "runtime/pins.txt" => "libffi 2\n"))
    other = clone("other")
    commit(other, "chore: move libffi to 3", "runtime/pins.txt" => "libffi 3\n")
    git(other, "push", "--quiet", "origin", "HEAD:trunk")

    out, status = push

    assert_equal 1, status.exitstatus, out
    assert_includes out, "conflict"
    assert_equal ["chore: move libffi to 3", "base"], trunk
  end

  def test_moves_made_on_a_commit_trunk_does_not_hold_are_refused
    commit(@author, "chore: something trunk never took", "README.md" => "aside\n")
    git(@author, "push", "--quiet", "origin", "HEAD:refs/heads/aside")
    hand_on(commit(@author, "chore: move libffi to 2", "runtime/pins.txt" => "libffi 2\n"))

    out, status = push

    assert_equal 1, status.exitstatus, out
    assert_includes out, "not on trunk"
    assert_equal ["base"], trunk
  end

  def test_moves_that_change_a_file_under_github_are_refused
    hand_on(commit(@author, "chore: move libffi to 2", "runtime/pins.txt" => "libffi 2\n", ".github/workflows/ci.yml" => "on: push\n"))

    out, status = push

    assert_equal 1, status.exitstatus, out
    assert_includes out, ".github"
    assert_equal ["base"], trunk
  end

  # The bundle of the move at +tip+, the author's HEAD, and the commit
  # before it, as the watch hands them on.
  private def hand_on(tip)
    base = git(@author, "rev-parse", "#{tip}~1").strip
    FileUtils.mkdir_p(@moves)
    git(@author, "bundle", "create", "--quiet", File.join(@moves, "moves.bundle"), "#{base}..HEAD")
    File.write(File.join(@moves, "base"), "#{base}\n")
  end

  # Runs the push job's scripts in order, in a checkout of trunk as
  # actions/checkout leaves it, with GitHub's URLs led where the class
  # comment says; stops at the first that fails.
  private def push
    checkout = clone("checkout")
    git(checkout, "remote", "set-url", "origin", REPOSITORY)
    env = GIT_ENV.merge(
      "GIT_CONFIG_COUNT" => "3",
      "GIT_CONFIG_KEY_0" => "url.#{@origin}.insteadOf", "GIT_CONFIG_VALUE_0" => REPOSITORY,
      "GIT_CONFIG_KEY_1" => "url.#{File.join(@dir, 'nowhere.git')}.pushInsteadOf", "GIT_CONFIG_VALUE_1" => REPOSITORY,
      "GIT_CONFIG_KEY_2" => "url.#{@origin}.insteadOf", "GIT_CONFIG_VALUE_2" => "https://x-access-token:token@github.com/setdef/Fledge",
      "MOVES" => @moves, "PUSH_TOKEN" => "token", "GITHUB_SERVER_URL" => "https://github.com", "GITHUB_REPOSITORY" => "setdef/Fledge"
    )
    output = +""
    status = nil
    scripts.each do |script|
      out, status = Open3.capture2e(env, "bash", "--noprofile", "--norc", "-eo", "pipefail", "-c", script, chdir: checkout)
      output << out
      break unless status.success?
    end
    [output, status]
  end

  private def scripts
    steps = YAML.safe_load_file(WORKFLOW, aliases: true).dig("jobs", "push", "steps") or flunk "pin-watch.yml has no push job"
    steps.filter_map { |step| step["run"] }
  end

  private def trunk
    git(@dir, "--git-dir", @origin, "log", "--format=%s", "trunk").lines(chomp: true)
  end

  private def clone(name)
    path = File.join(@dir, name)
    git(@dir, "clone", "--quiet", @origin, path)
    git(path, "checkout", "--quiet", "-B", "trunk")
    path
  end

  # Commits +files+ in the clone at +path+, and answers the commit.
  private def commit(path, subject, files)
    files.each do |name, text|
      FileUtils.mkdir_p(File.dirname(File.join(path, name)))
      File.write(File.join(path, name), text)
    end
    git(path, "add", "--all")
    git(path, "commit", "--quiet", "-m", subject)
    git(path, "rev-parse", "HEAD").strip
  end

  private def git(dir, *args)
    out, status = Open3.capture2e(GIT_ENV, "git", *args, chdir: dir)
    raise "git #{args.join(' ')}: #{out}" unless status.success?

    out
  end
end
