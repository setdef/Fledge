# frozen_string_literal: true

require "fileutils"
require "rubygems"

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
# in no cache the path reads. This copies it from the shared Ruby's cache.
# It makes no request: a Bundler with no .gem file anywhere stops it, with
# the command that brings the file.
class BundlerGem
  # +spec+ is the Bundler that is running, and +path+ the folders of
  # RubyGems' path.
  def initialize(spec: Gem.loaded_specs.fetch("bundler"), path: Gem.path)
    @spec = spec
    @path = path
  end

  # Leaves the .gem file in the cache of the first folder of the path,
  # unless a cache of the path holds it, and answers that file's path.
  # Raises when no .gem file of the Bundler exists on this computer.
  def call
    name = File.basename(@spec.cache_file)
    held = @path.map { |folder| File.join(folder, "cache", name) }.find { |file| File.file?(file) }
    return held if held
    raise missing(name) unless File.file?(@spec.cache_file)

    own = File.join(@path.first, "cache", name)
    FileUtils.mkdir_p(File.dirname(own))
    FileUtils.cp(@spec.cache_file, own)
    own
  end

  # What to do when no .gem file of the running Bundler exists: install
  # that Bundler as a gem, which leaves its file in the cache.
  private def missing(name)
    "no #{name} in any cache of RubyGems' path, and Fledge's builds need it. Bring it with: " \
      "gem install bundler -v #{@spec.version} --install-dir #{@path.first}"
  end
end

BundlerGem.new.call if $PROGRAM_NAME == __FILE__
