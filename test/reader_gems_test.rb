# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/gems"
require_relative "../tasks/reader_gems"

# The gems a build of a runtime reads compiled files with, taken as
# Gemfile.lock locks them from the cache of downloads, so that nothing
# here reaches the network.
class ReaderGemsTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    @downloads = DownloadCache.new(File.join(@dir, "downloads"))
    @built = ReaderGems::NAMES.map { |name| FakeGem.build(@dir, name, "9.8.7") }
    @built.each do |gem|
      kept = File.join(@dir, "downloads", gem.sha256)
      FileUtils.mkdir_p(kept)
      FileUtils.cp(gem.path, kept)
    end
    @lockfile = File.join(@dir, "Gemfile.lock")
    File.write(@lockfile, "CHECKSUMS\n#{@built.map { |gem| "  #{gem.lock_name} sha256=#{gem.sha256}\n" }.join}")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def load_into(folders, loaded: {})
    ReaderGems::LoadPath.new(downloads: @downloads, loaded:, folders:).add(ReaderGems.locked(File.read(@lockfile)))
    folders
  end

  def test_each_gem_is_unpacked_from_its_locked_file_and_put_first_on_the_load_path
    load_path = load_into(["/ruby"])

    assert_equal "/ruby", load_path.last
    ReaderGems::NAMES.each do |name|
      assert load_path.any? { |folder| File.file?(File.join(folder, "#{name}.rb")) }, name
    end
    assert_equal load_path, load_into(load_path.dup)
  end

  def test_a_gem_bundler_has_activated_at_the_locked_version_is_left_to_it
    loaded = ReaderGems::NAMES.to_h { |name| [name, Gem::Specification.new(name, "9.8.7")] }

    assert_empty load_into([], loaded:)
  end

  def test_a_gem_of_another_version_is_passed_over_for_the_locked_one
    loaded = { "elftools" => Gem::Specification.new("elftools", "1.0.0") }

    assert_equal ReaderGems::NAMES.size, load_into([], loaded:).size
  end

  def test_the_repositorys_lockfile_locks_each_with_a_sha_256
    assert_equal ReaderGems::NAMES, ReaderGems.locked.map(&:name)
  end

  def test_a_lockfile_without_one_of_them_is_an_error
    error = assert_raises(RuntimeError) { ReaderGems.locked("CHECKSUMS\n") }

    assert_equal "Gemfile.lock lists no SHA-256 for elftools", error.message
  end
end
