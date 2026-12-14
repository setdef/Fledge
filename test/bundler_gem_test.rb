# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/bundler_gem"

# Where tasks/bundler_gem.rb leaves the Bundler's .gem file, asserted on
# folders in a temporary directory and a stand-in for the download.
class BundlerGemTest < Minitest::Test
  Spec = Struct.new(:cache_file)

  # Writes the file a download would, as RubyGems does: in the cache of
  # the folder it is given.
  class Fetcher
    attr_reader :asked

    def download(spec, source, folder)
      @asked = [spec, source, folder]
      File.binwrite(File.join(folder, "cache", File.basename(spec.cache_file)), "downloaded")
    end
  end

  def setup
    @dir = Dir.mktmpdir("bundler-gem")
    @workspace = File.join(@dir, "workspace")
    @shared = File.join(@dir, "shared")
    FileUtils.mkdir_p([File.join(@workspace, "cache"), File.join(@shared, "cache")])
    @spec = Spec.new(File.join(@shared, "cache", "bundler-4.0.20.gem"))
    @fetcher = Fetcher.new
  end

  def teardown = FileUtils.rm_rf(@dir)

  def call = BundlerGem.new(spec: @spec, path: [@workspace], fetcher: @fetcher).call

  def test_a_gem_file_only_the_shared_ruby_holds_is_copied_into_the_path
    File.binwrite(@spec.cache_file, "shared")

    assert_equal File.join(@workspace, "cache", "bundler-4.0.20.gem"), call
    assert_equal "shared", File.binread(File.join(@workspace, "cache", "bundler-4.0.20.gem"))
    assert_nil @fetcher.asked
  end

  def test_a_gem_file_a_cache_of_the_path_holds_is_left_as_it_is
    File.binwrite(File.join(@workspace, "cache", "bundler-4.0.20.gem"), "installed")
    File.binwrite(@spec.cache_file, "shared")

    assert_equal File.join(@workspace, "cache", "bundler-4.0.20.gem"), call
    assert_equal "installed", File.binread(File.join(@workspace, "cache", "bundler-4.0.20.gem"))
  end

  def test_a_bundler_with_no_gem_file_anywhere_is_downloaded_into_the_first_folder
    FileUtils.rm_rf(@workspace)

    assert_equal File.join(@workspace, "cache", "bundler-4.0.20.gem"), call
    assert_equal [@spec, Gem.default_sources.first, @workspace], @fetcher.asked
    assert_equal "downloaded", File.binread(File.join(@workspace, "cache", "bundler-4.0.20.gem"))
  end
end
