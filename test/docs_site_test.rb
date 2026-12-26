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
