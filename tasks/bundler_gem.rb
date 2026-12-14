# frozen_string_literal: true

require "fileutils"
require "rubygems"
require "rubygems/remote_fetcher"

# Puts the .gem file of the Bundler that runs Fledge's bundle in a cache
# that RubyGems' path reads. Fledge's builds of the fixtures take that
# Bundler's .gem file from RubyGems' path (Fledge::GemFetcher), and
# Parity installs it from there, so that no test asks a server for it.
#
# tasks/setup.rb runs this under bundle exec, after the bundle is
# installed. Where the bundle goes into the workspace (BUNDLE_PATH, as on
# CI), the path under bundle exec holds only the workspace's folder. The
# Ruby that mise installed is shared by every workspace of a computer, so
# when an earlier workspace left the locked Bundler there, Bundler runs
# that copy and installs nothing into the workspace, and its .gem file is
# in no cache the path reads. A Bundler that is a default gem of the Ruby
# has no .gem file at all, so then this downloads it.
class BundlerGem
  # +spec+ is the Bundler that is running, +path+ the folders of
  # RubyGems' path, and +fetcher+ what downloads a gem (RubyGems').
  def initialize(spec: Gem.loaded_specs.fetch("bundler"), path: Gem.path, fetcher: Gem::RemoteFetcher.fetcher)
    @spec = spec
    @path = path
    @fetcher = fetcher
  end

  # Leaves the .gem file in the cache of the first folder of the path,
  # unless a cache of the path holds it, and answers that file's path.
  def call
    name = File.basename(@spec.cache_file)
    held = @path.map { |folder| File.join(folder, "cache", name) }.find { |file| File.file?(file) }
    return held if held

    own = File.join(@path.first, "cache", name)
    FileUtils.mkdir_p(File.dirname(own))
    File.file?(@spec.cache_file) ? FileUtils.cp(@spec.cache_file, own) : @fetcher.download(@spec, Gem.default_sources.first, @path.first)
    own
  end
end

BundlerGem.new.call if $PROGRAM_NAME == __FILE__
