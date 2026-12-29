# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/docs_site"

# The command bin/build-site runs to build the documentation site, with the
# release of RDoculous that docs.yml publishes it with.
class DocsSiteTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  PINS = "---\nsetdef/RDoculous:\n  tag: v9.8.7\n  commit: #{'0' * 40}\n".freeze

  # RDoculous has builds for Linux and Windows.
  def test_linux_and_windows_build_with_the_pinned_release_that_mise_installs
    %w[x86_64-linux aarch64-linux x64-mingw-ucrt].each do |platform|
      with_checkout do |root|
        expected = %w[mise exec github:setdef/RDoculous[strip_components=1,bin_path=.]@9.8.7 -- rdoculous build --output]

        assert_equal expected + [File.join(root, "tmp/site")], site(root, platform).command, platform
      end
    end
  end

  def test_a_mac_builds_in_a_linux_container_that_is_pinned_by_its_digest
    with_checkout do |root|
      command = site(root, "arm64-darwin25").command

      assert_equal %w[docker run --rm], command.first(3)
      assert_includes command.each_cons(2), ["--volume", "#{root}:#{root}"]
      assert_includes command.each_cons(2), ["--workdir", root]
      assert(command.any? { |argument| argument.match?(/\Abuildpack-deps:\S+@sha256:\h{64}\z/) })
      assert_equal ["9.8.7", File.join(root, "tmp/site")], command.last(2)
    end
  end

  # git in the container reads a worktree's repository, which is outside the
  # checkout, and a folder given for the site has to be there too.
  def test_the_container_mounts_what_is_outside_the_checkout
    with_checkout do |root|
      command = DocsSite.new(root:, output: "/elsewhere/site", platform: "arm64-darwin25", mounts: -> { ["/repository/.git:/repository/.git"] }).command

      assert_includes command.each_cons(2), ["--volume", "/repository/.git:/repository/.git"]
      assert_includes command.each_cons(2), ["--volume", "#{File.expand_path('/elsewhere')}:#{File.expand_path('/elsewhere')}"]
    end
  end

  def test_the_record_of_pins_gives_the_release
    record = YAML.safe_load_file(File.join(ROOT, ".config/workflow-pins.yml"))

    assert_equal record.fetch("setdef/RDoculous").fetch("tag"), "v#{DocsSite.new(root: ROOT).release}"
  end

  # An older version's settings of the site don't fit the releases since, on
  # its release/ branch or on the branch the build cop tries its commit on.
  def test_an_older_versions_commit_fetches_no_release
    with_clone(tags: %w[v1.0.0 v1.1.0], headings: %w[1.0.1 1.0.0]) do |_root, tags|
      assert_empty tags.call
    end
  end

  # A patch of the same minor version can be out since the commit, as when the
  # build cop tries the commit a release was made on.
  def test_the_newest_versions_commit_fetches_every_release
    with_clone(tags: %w[v1.0.1 v1.1.0 v1.1.1], headings: %w[1.1.0 1.0.1]) do |_root, tags|
      assert_equal %w[v1.0.1 v1.1.0 v1.1.1], tags.call
    end
  end

  # Cutter dates the heading of what a run releases before there is a tag.
  def test_a_commit_that_dates_a_version_not_yet_tagged_fetches_every_release
    with_clone(tags: %w[v1.0.0], headings: %w[1.1.0 1.0.0]) do |_root, tags|
      assert_equal %w[v1.0.0], tags.call
    end
  end

  # Yields a shallow clone, as CI's is, of a repository with a release tag of
  # each of +tags+, whose changelog heads +headings+, and a lambda that fetches
  # the releases and answers the clone's tags.
  private def with_clone(tags:, headings:)
    Dir.mktmpdir do |folder|
      origin = File.join(folder, "origin")
      root = File.join(folder, "clone")
      git(folder, "init", "-q", origin)
      File.write(File.join(origin, "CHANGELOG.md"), headings.map { |version| "## [#{version}] - 2027-01-01\n" }.join("\n"))
      git(origin, "add", "CHANGELOG.md")
      git(origin, "-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "core.hooksPath=#{folder}", "commit", "-q", "-m", "release")
      tags.each { |tag| git(origin, "tag", tag) }
      git(folder, "clone", "-q", "--depth", "1", "--no-tags", "file://#{'/' unless origin.start_with?('/')}#{origin}", root)
      yield root, lambda {
        capture_io { site(root, "x86_64-linux").fetch_releases }
        git(root, "tag").split
      }
    end
  end

  private def git(folder, *)
    out, status = Open3.capture2e("git", *, chdir: folder)
    raise out unless status.success?

    out
  end

  private def site(root, platform) = DocsSite.new(root:, platform:, mounts: -> { [] })

  private def with_checkout
    Dir.mktmpdir do |folder|
      root = File.realpath(folder)
      Dir.mkdir(File.join(root, ".config"))
      File.write(File.join(root, ".config/workflow-pins.yml"), PINS)
      yield root
    end
  end
end
