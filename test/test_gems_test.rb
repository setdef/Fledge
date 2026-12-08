# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/test_gems"

# Which gems tasks/test_gems.rb fetches for the integration tests, asserted
# on the gems it hands a recorder in place of Fledge::GemFetcher, so no
# file is downloaded.
class TestGemsTest < Minitest::Test
  # Stands in for Fledge::GemFetcher: records each gem it is asked for.
  class Recorder
    attr_reader :fetched

    def initialize = @fetched = []

    def fetch(gem)
      @fetched << gem
      "/cache/#{gem.file_name}"
    end
  end

  SUMS = {
    "sqlite3 (2.10.2)" => "1" * 64,
    "sqlite3 (2.10.2-x86_64-linux-gnu)" => "2" * 64,
    "sqlite3 (2.10.2-x86_64-linux-musl)" => "3" * 64,
    "sqlite3 (2.10.2-arm64-darwin)" => "4" * 64,
    "i18n (1.15.2)" => "5" * 64,
    "bundler (4.0.20)" => "6" * 64,
  }.freeze

  def setup
    @dir = Dir.mktmpdir("test-gems")
    @fetcher = Recorder.new
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Every gem the lockfile's CHECKSUMS hold for any platform or for this
  # computer's, Bundler among them: what any build here can take, the
  # source build too. A gem from a folder has no checksum, and nothing to
  # fetch.
  def test_it_fetches_each_checksummed_gem_built_for_any_platform_or_for_this_ones
    paths = TestGems.new(lockfiles: [lockfile("app", SUMS)], platform: Gem::Platform.new("x86_64-linux"), fetcher: @fetcher).fetch

    assert_equal ["sqlite3-2.10.2.gem", "sqlite3-2.10.2-x86_64-linux-gnu.gem", "i18n-1.15.2.gem", "bundler-4.0.20.gem"],
      @fetcher.fetched.map(&:file_name)
    assert_equal ["2" * 64, "https://rubygems.org/"], [@fetcher.fetched[1].sha256, @fetcher.fetched[1].remote]
    assert_equal @fetcher.fetched.map { |gem| "/cache/#{gem.file_name}" }, paths
  end

  def test_a_mac_takes_the_build_for_its_processor_whatever_its_darwin_version
    TestGems.new(lockfiles: [lockfile("app", SUMS)], platform: Gem::Platform.new("arm64-darwin-25"), fetcher: @fetcher).fetch

    assert_equal ["sqlite3-2.10.2.gem", "sqlite3-2.10.2-arm64-darwin.gem", "i18n-1.15.2.gem", "bundler-4.0.20.gem"],
      @fetcher.fetched.map(&:file_name)
  end

  def test_a_gem_two_lockfiles_lock_is_fetched_once
    others = { "i18n (1.15.2)" => "5" * 64, "rake (13.4.2)" => "7" * 64 }
    lockfiles = [lockfile("one", SUMS), lockfile("two", others)]

    TestGems.new(lockfiles:, platform: Gem::Platform.new("x86_64-linux-musl"), fetcher: @fetcher).fetch

    assert_equal ["sqlite3-2.10.2.gem", "sqlite3-2.10.2-x86_64-linux-musl.gem", "i18n-1.15.2.gem", "bundler-4.0.20.gem", "rake-13.4.2.gem"],
      @fetcher.fetched.map(&:file_name)
  end

  # A gem the fixture keeps in its vendor/cache, as it keeps the gems
  # written for the tests (tasks/fixture_gems.rb), is the build's already,
  # and RubyGems.org has no such gem to fetch.
  def test_a_gem_in_the_fixtures_vendor_cache_is_not_fetched
    path = lockfile("app", SUMS)
    FileUtils.mkdir_p(File.join(File.dirname(path), "vendor", "cache"))
    File.write(File.join(File.dirname(path), "vendor", "cache", "i18n-1.15.2.gem"), "")

    TestGems.new(lockfiles: [path], platform: Gem::Platform.new("x86_64-linux"), fetcher: @fetcher).fetch

    assert_equal ["sqlite3-2.10.2.gem", "sqlite3-2.10.2-x86_64-linux-gnu.gem", "bundler-4.0.20.gem"], @fetcher.fetched.map(&:file_name)
  end

  # The fixtures it reads by default are those of the builds of
  # test/integration/built_app_test.rb, and each has a lockfile.
  def test_the_lockfiles_it_reads_by_default_are_there
    TestGems::LOCKFILES.each { |path| assert_path_exists path }
  end

  # A lockfile whose CHECKSUMS section holds +sums+, beside a gem from a
  # folder, which has none.
  private def lockfile(name, sums)
    path = File.join(@dir, name, "Gemfile.lock")
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "PATH\n  remote: .\n  specs:\n    #{name} (0.1.0)\n\nGEM\n  remote: https://rubygems.org/\n  specs:\n\n" \
      "CHECKSUMS\n#{sums.map { |lock_name, sha256| "  #{lock_name} sha256=#{sha256}\n" }.join}  #{name} (0.1.0)\n\n" \
      "BUNDLED WITH\n  4.0.20\n")
    path
  end
end
