# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/bundler_gem"

# Where tasks/bundler_gem.rb leaves the Bundler's .gem file, asserted on
# folders in a temporary directory.
class BundlerGemTest < Minitest::Test
  Spec = Struct.new(:cache_file, :version)

  def setup
    @dir = Dir.mktmpdir("bundler-gem")
    @workspace = File.join(@dir, "workspace")
    @shared = File.join(@dir, "shared")
    FileUtils.mkdir_p([File.join(@workspace, "cache"), File.join(@shared, "cache")])
    @spec = Spec.new(File.join(@shared, "cache", "bundler-4.0.20.gem"), "4.0.20")
  end

  def teardown = FileUtils.rm_rf(@dir)

  def call = BundlerGem.new(spec: @spec, path: [@workspace]).call

  def test_a_gem_file_only_the_shared_ruby_holds_is_copied_into_the_path
    File.binwrite(@spec.cache_file, "shared")

    assert_equal File.join(@workspace, "cache", "bundler-4.0.20.gem"), call
    assert_equal "shared", File.binread(File.join(@workspace, "cache", "bundler-4.0.20.gem"))
  end

  def test_a_gem_file_a_cache_of_the_path_holds_is_left_as_it_is
    File.binwrite(File.join(@workspace, "cache", "bundler-4.0.20.gem"), "installed")
    File.binwrite(@spec.cache_file, "shared")

    assert_equal File.join(@workspace, "cache", "bundler-4.0.20.gem"), call
    assert_equal "installed", File.binread(File.join(@workspace, "cache", "bundler-4.0.20.gem"))
  end

  def test_a_bundler_with_no_gem_file_anywhere_stops_with_the_command_that_brings_it
    error = assert_raises(RuntimeError) { call }

    assert_equal "no bundler-4.0.20.gem in any cache of RubyGems' path, and Fledge's builds need it. Bring it with: " \
      "gem install bundler -v 4.0.20 --install-dir #{@workspace}", error.message
    refute_path_exists File.join(@workspace, "cache", "bundler-4.0.20.gem")
  end
end
