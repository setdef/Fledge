# frozen_string_literal: true

require_relative "../test_helper"
require "open3"
require "yaml"

# cut.yml's tag job, its scripts run as the runner runs them, on a real
# clone of a real origin. GitHub's URL for the repository leads to the
# origin for a fetch, and nowhere for a push; only the URL that carries
# the token leads to the origin for a push. So a tag reaches the
# repository only through the App's token.
class CutTagTest < Minitest::Test
  WORKFLOW = File.expand_path("../../.github/workflows/cut.yml", __dir__)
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
    @dir = Dir.mktmpdir("cut-tag")
    @origin = File.join(@dir, "origin.git")
    git(@dir, "init", "--quiet", "--bare", "--initial-branch=trunk", @origin)
    @author = clone("author")
    @released = commit(@author, "feat: the commit that passed", "a.txt" => "1\n")
    commit(@author, "feat: a later commit", "a.txt" => "2\n")
    git(@author, "push", "--quiet", "origin", "HEAD:trunk")
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  # A commit older than trunk's tip is tagged, as cut.yml may be asked to.
  def test_an_older_commit_of_trunk_is_tagged_through_the_apps_token
    out, status = tag(commit: @released)

    assert_predicate status, :success?, out
    assert_equal "tag", git(@dir, "--git-dir", @origin, "cat-file", "-t", "refs/tags/v0.18.0").strip
    assert_equal @released, git(@dir, "--git-dir", @origin, "rev-parse", "refs/tags/v0.18.0^{commit}").strip
    assert_includes git(@dir, "--git-dir", @origin, "cat-file", "-p", "refs/tags/v0.18.0"), "v0.18.0"
  end

  def test_the_handed_on_values_reach_the_next_job_as_outputs
    out, status, outputs = tag(commit: @released)

    assert_predicate status, :success?, out
    assert_equal "commit=#{@released}\nversion=0.18.0\n", outputs
  end

  def test_a_commit_that_is_not_the_one_asked_for_is_refused
    other = "f" * 40
    out, status = tag(commit: @released, requested: other)

    assert_equal 1, status.exitstatus, out
    assert_includes out, "asked to release #{other}"
    assert_empty tags
  end

  def test_a_commit_off_trunk_is_refused
    git(@author, "checkout", "--quiet", "-b", "aside", @released)
    aside = commit(@author, "feat: never taken by trunk", "b.txt" => "x\n")
    git(@author, "push", "--quiet", "origin", "HEAD:refs/heads/aside")

    out, status = tag(commit: aside)

    assert_equal 1, status.exitstatus, out
    assert_includes out, "#{aside} is not on trunk"
    assert_empty tags
  end

  # The version becomes part of a ref name and a URL's path.
  def test_a_version_that_is_not_three_numbers_is_refused
    ["0.18", "0.18.0 --force", "v0.18.0", "../../x", ""].each do |version|
      out, status = tag(commit: @released, version:)

      assert_equal 1, status.exitstatus, "#{version.inspect}: #{out}"
      assert_empty tags
    end
  end

  def test_a_commit_that_is_not_forty_hex_digits_is_refused
    out, status = tag(commit: "trunk")

    assert_equal 1, status.exitstatus, out
    assert_empty tags
  end

  def test_a_version_that_is_tagged_already_is_not_tagged_again
    tag(commit: @released)

    out, status = tag(commit: git(@author, "rev-parse", "HEAD").strip)

    refute_predicate status, :success?, out
    assert_equal @released, git(@dir, "--git-dir", @origin, "rev-parse", "refs/tags/v0.18.0^{commit}").strip
  end

  # Runs the tag job's scripts in order, in a checkout of trunk as
  # actions/checkout leaves it, with GitHub's URLs led where the class
  # comment says; stops at the first that fails. Answers the output, the
  # last status, and what the first wrote to GITHUB_OUTPUT.
  private def tag(commit:, requested: commit, version: "0.18.0")
    checkout = clone("checkout")
    git(checkout, "remote", "set-url", "origin", REPOSITORY)
    outputs = File.join(@dir, "outputs")
    File.write(outputs, "")
    env = GIT_ENV.merge(
      "GIT_CONFIG_COUNT" => "3",
      "GIT_CONFIG_KEY_0" => "url.#{@origin}.insteadOf", "GIT_CONFIG_VALUE_0" => REPOSITORY,
      "GIT_CONFIG_KEY_1" => "url.#{File.join(@dir, 'nowhere.git')}.pushInsteadOf", "GIT_CONFIG_VALUE_1" => REPOSITORY,
      "GIT_CONFIG_KEY_2" => "url.#{@origin}.insteadOf", "GIT_CONFIG_VALUE_2" => "https://x-access-token:token@github.com/setdef/Fledge",
      "CHECKED" => commit, "REQUESTED" => requested, "VERSION" => version, "TAG_TOKEN" => "token",
      "GITHUB_OUTPUT" => outputs, "GITHUB_SERVER_URL" => "https://github.com", "GITHUB_REPOSITORY" => "setdef/Fledge"
    )
    output = +""
    status = nil
    scripts.each do |script|
      out, status = Open3.capture2e(env, "bash", "--noprofile", "--norc", "-eo", "pipefail", "-c", script, chdir: checkout)
      output << out
      break unless status.success?
      env = env.merge("COMMIT" => commit)
    end
    [output, status, File.read(outputs)]
  end

  # The scripts of the job's steps that run one, the take of the commit
  # and version and the tag's push, in order.
  private def scripts
    steps = YAML.safe_load_file(WORKFLOW, aliases: true).dig("jobs", "tag", "steps") or flunk "cut.yml has no tag job"
    steps.filter_map { |step| step["run"] }
  end

  private def tags
    git(@dir, "--git-dir", @origin, "tag", "--list").lines(chomp: true)
  end

  private def clone(name)
    path = File.join(@dir, name)
    FileUtils.rm_rf(path)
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
