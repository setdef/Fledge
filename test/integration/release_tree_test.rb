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

  # Each of these writes fake runtimes for fledge build to find, and
  # fledge build looks for the name the pins hold for a platform. The
  # last two run it with the pins the gem ships.
  WRITING_RUNTIMES = %w[
    test/build_command_test.rb
    test/build_from_test.rb
    test/mobile_build_test.rb
    test/integration/assembly_tools_test.rb
    test/integration/build_from_tools_test.rb
    test/integration/build_output_test.rb
    test/integration/mobile_parity_projects_test.rb
  ].freeze

  def test_the_tests_that_read_the_version_and_the_pins_pass_in_a_release_commit
    Dir.mktmpdir do |dir|
      copy_tracked_files(dir)
      release = ReleaseCommit.new(root: dir)
      release.write(next_patch(release.current), date: "2026-01-01")

      assert_pass(TESTS, dir, "a release commit")
    end
  end

  # A version bump reaches a tree before its pins do, and a test that
  # writes a runtime for fledge build must not depend on the two
  # agreeing: fledge build looks for the name the pins hold.
  def test_the_tests_that_write_a_runtime_pass_after_a_version_bump_with_the_last_versions_pins
    Dir.mktmpdir do |dir|
      copy_tracked_files(dir)
      release = ReleaseCommit.new(root: dir)
      before = release.current
      release.write(next_patch(before), date: "2026-01-01")
      File.write(File.join(dir, ReleaseCommit::PINS), pins_of(before))

      assert_pass(WRITING_RUNTIMES, dir, "a tree whose pins are #{before}'s")
    end
  end

  private def assert_pass(tests, dir, tree)
    env = bundle_of(dir).merge(runtimes_of(dir))
    tests.each do |test|
      out, status = Open3.capture2e(env, RbConfig.ruby, "-Itest", "-Ilib", test, chdir: dir)

      assert_predicate status, :success?, "#{test} fails in #{tree}:\n#{out}"
    end
  end

  # The pins of +version+'s runtimes, as a release's SHA256SUMS holds
  # them.
  private def pins_of(version)
    (Fledge::Platform.names + Fledge::MobilePlatform.names).sort.map do |platform|
      "#{'0' * 64}  #{Fledge::Runtimes.file_name(platform, version:)}\n"
    end.join
  end

  # The environment that has the copy's Gemfile and lock be Bundler's. Bundler
  # reads the lock from BUNDLE_LOCKFILE too, so a copy given only a Gemfile
  # writes its bumped lock over the checkout's.
  private def bundle_of(dir)
    { "BUNDLE_GEMFILE" => File.join(dir, "Gemfile"), "BUNDLE_LOCKFILE" => File.join(dir, "Gemfile.lock") }
  end

  # Where the copy's tests find the real Windows runtime, on a computer
  # that has one: the tests that run its launchers and rcedit fail or skip
  # without it. They look for it by the copy's version, which the release
  # bumped, and the runtime this checkout holds is named for the checkout's
  # version, so the copy gets it under the name it looks for. Where there is
  # no such runtime, the copy needs none.
  private def runtimes_of(dir)
    archive = FakeRuntime.windows_archive or return {}
    folder = File.join(dir, "tmp", "runtime")
    FileUtils.mkdir_p(folder)
    FileUtils.cp(archive, File.join(folder, Fledge::Runtimes.file_name(Fledge::Platform.local, version: ReleaseCommit.new(root: dir).current)))
    { "FLEDGE_RUNTIME_DIR" => folder }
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
