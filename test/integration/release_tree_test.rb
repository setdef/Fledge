# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../test_helper"
require_relative "../../tasks/release_commit"

# A release commit's tree, as cut.yml's release commit makes it, with the
# tests that read the version, the runtimes, and their pins. The release
# commit's run is a full run, so a test that fails there stops the release.
class ReleaseTreeTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  # Each of these reads what a release commit rewrites: the version, the
  # pins, and the runtimes' names. The last two failed in a release
  # commit's run.
  TESTS = %w[
    test/runtimes_test.rb
    test/runtime_pins_test.rb
    test/build_command_test.rb
    test/integration/build_output_test.rb
    test/integration/mobile_parity_projects_test.rb
  ].freeze

  def test_the_tests_that_read_the_version_and_the_pins_pass_in_a_release_commit
    Dir.mktmpdir do |dir|
      copy_tracked_files(dir)
      release = ReleaseCommit.new(root: dir)
      release.write(next_patch(release.current), date: "2026-01-01")

      TESTS.each do |test|
        out, status = Open3.capture2e(bundle_of(dir), RbConfig.ruby, "-Itest", "-Ilib", test, chdir: dir)

        assert_predicate status, :success?, "#{test} fails in a release commit:\n#{out}"
      end
    end
  end

  # The environment that has the copy's Gemfile and lock be Bundler's. Bundler
  # reads the lock from BUNDLE_LOCKFILE too, so a copy given only a Gemfile
  # writes its bumped lock over the checkout's.
  private def bundle_of(dir)
    { "BUNDLE_GEMFILE" => File.join(dir, "Gemfile"), "BUNDLE_LOCKFILE" => File.join(dir, "Gemfile.lock") }
  end

  private def next_patch(version) = version.sub(/\d+\z/) { |patch| patch.to_i + 1 }

  private def copy_tracked_files(dir)
    files, status = Open3.capture2("git", "-C", ROOT, "ls-files", "-z")
    raise "git ls-files failed" unless status.success?

    files.split("\0").each do |file|
      FileUtils.mkdir_p(File.join(dir, File.dirname(file)))
      FileUtils.cp(File.join(ROOT, file), File.join(dir, file), preserve: true)
    end
  end
end
