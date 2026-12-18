# frozen_string_literal: true

require "fileutils"
require_relative "fledge_app"
require_relative "runtime_builder"

# The files a release of Fledge publishes, gathered from the CI run of the
# commit it releases into one folder: every runtime asset that run built,
# the gem built from the commit, and the licensing page written from those
# runtimes (tasks/licensing_page.rb), which the tagged tree's copy may
# not yet match. No example app is among them: a developer builds an
# example from its source. ci.yml's release-files job
# gathers them, and uploads the folder as the artifact that Cutter's
# release job publishes, with a SHA256SUMS that Cutter writes over all of
# them.
#
#   ruby tasks/release_files.rb RUNTIMES GEM PAGE OUT [APPS]
#
# With APPS, a folder of the Fledge app's archive for each desktop
# platform (tasks/fledge_app.rb), it gathers those too, named for the
# release. ci.yml passes none while no release publishes the app (issue
# 513).
#
# Nothing is gathered unless the runtimes are exactly the ones this
# commit's Fledge downloads (RuntimeBuilder.release_assets) and the gem
# this version's, so that a platform whose job uploaded nothing, or a
# stray file, stops the release before anything is published.
module ReleaseFiles
  # The files found are not exactly the ones a release publishes.
  class Mismatch < StandardError; end

  # Moves the files of a release of +version+ from the folder +runtimes+
  # and the file +gem+ into the folder +to+, copies the licensing page
  # +page+ there under the name the release gives it, and returns their
  # names, sorted. Given the folder +apps+, it moves each desktop
  # platform's Fledge app there too, under the name the release gives it
  # (FledgeApp.asset). Raises Mismatch, and moves nothing, unless each
  # runtime, app, and the gem is exactly what the release publishes.
  def self.gather(runtimes:, gem:, page:, to:, apps: nil, version: Fledge::VERSION)
    exactly("runtimes", Dir.children(runtimes), RuntimeBuilder.release_assets(version:))
    raise Mismatch, "#{gem} is not fledge-#{version}.gem" unless File.basename(gem) == "fledge-#{version}.gem"

    platforms = apps ? Fledge::Platform.names.map { |name| Fledge::Platform.find(name) } : []
    exactly("Fledge apps", Dir.children(apps), platforms.map { |platform| FledgeApp.archive(platform) }) if apps
    FileUtils.mkdir_p(to)
    sources = Dir.children(runtimes).map { |name| File.join(runtimes, name) } + [gem]
    sources.each { |path| FileUtils.mv(path, File.join(to, File.basename(path))) }
    platforms.each { |platform| FileUtils.mv(File.join(apps, FledgeApp.archive(platform)), File.join(to, FledgeApp.asset(platform, version:))) }
    FileUtils.cp(page, File.join(to, "fledge-#{version}-licensing.md"))
    Dir.children(to).sort
  end

  # Raises Mismatch unless the names +found+ are the names +expected+,
  # saying which +what+ are missing and which unexpected.
  def self.exactly(what, found, expected)
    missing = expected - found
    unexpected = found - expected
    return if missing.empty? && unexpected.empty?

    raise Mismatch, "The #{what} are not the release's (missing: #{missing.join(', ')}; unexpected: #{unexpected.join(', ')})"
  end
end

if $PROGRAM_NAME == __FILE__
  runtimes, gem, page, out, apps = ARGV
  abort "usage: ruby tasks/release_files.rb RUNTIMES GEM PAGE OUT [APPS]" unless out
  begin
    puts ReleaseFiles.gather(runtimes:, gem:, page:, to: out, apps:)
  rescue ReleaseFiles::Mismatch => e
    abort "#{'::error::' if ENV['GITHUB_ACTIONS']}#{e.message}"
  end
end
