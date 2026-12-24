# frozen_string_literal: true

require "fileutils"
require_relative "../lib/fledge/default_contents"
require_relative "../lib/fledge/mobile_platform"
require_relative "../lib/fledge/platform"
require_relative "../lib/fledge/runtimes"
require_relative "../lib/fledge/sbom"
require_relative "../lib/fledge/version"
require_relative "fledge_app"
require_relative "runtime_builder"

# The files a release of Fledge publishes, gathered from the CI run of the
# commit it releases into one folder: every runtime asset that run built,
# and the licensing page written from those runtimes
# (tasks/licensing_page.rb), which the tagged tree's copy may not yet
# match; and each desktop platform's Fledge app. No gem is among them,
# since Fledge is installed as its app, as setdef's other apps built with
# Fledge are, and no example app: a developer builds an example from its
# source. ci.yml's
# release-files job gathers them, and uploads the folder as the artifact that Cutter's
# release job publishes, with a SHA256SUMS that Cutter writes over all of
# them.
#
#   ruby tasks/release_files.rb RUNTIMES PAGE OUT [APPS]
#
# With APPS, a folder of the Fledge app's archive for each desktop
# platform (tasks/fledge_app.rb), it gathers those too, as ci.yml does
# in a run Cutter releases from (issue 513).
#
# Nothing is gathered unless the run's files are exactly the ones a release
# publishes (RuntimeBuilder.release_assets), each kit among them, and the
# runtime of each kit (RuntimeBuilder.runtimes), which this checks and
# doesn't publish, so that a platform whose job uploaded nothing, or a
# stray file, stops the release before anything is published.
module ReleaseFiles
  # The files found are not exactly the ones a release publishes.
  class Mismatch < StandardError; end

  # A default runtime holds what only an app that opts in may.
  class OptInOnly < StandardError; end

  # Moves the files of a release of +version+ from the folder +runtimes+
  # into the folder +to+, copies the licensing page +page+ there under the
  # name the release gives it, and returns their names, sorted. Given the
  # folder +apps+, it moves each desktop platform's Fledge app there too
  # (FledgeApp.archive). Raises Mismatch, and moves nothing, unless each
  # runtime and app is exactly what the release publishes, and OptInOnly
  # when a default runtime holds what an app may only with the opt-in.
  def self.gather(runtimes:, page:, to:, apps: nil, version: Fledge::VERSION)
    assets = RuntimeBuilder.release_assets(version:)
    exactly("runtimes", Dir.children(runtimes), assets + RuntimeBuilder.runtimes(version:))
    check_default(runtimes, version)

    platforms = apps ? Fledge::Platform.names.map { |name| Fledge::Platform.find(name) } : []
    exactly("Fledge apps", Dir.children(apps), platforms.map { |platform| FledgeApp.archive(platform) }) if apps
    FileUtils.mkdir_p(to)
    assets.each { |name| FileUtils.mv(File.join(runtimes, name), File.join(to, name)) }
    platforms.each { |platform| FileUtils.mv(File.join(apps, FledgeApp.archive(platform)), to) }
    FileUtils.cp(page, File.join(to, "fledge-#{version}-licensing.md"))
    Dir.children(to).sort
  end

  # Raises OptInOnly when a default runtime in the folder +runtimes+ holds
  # what an app may only with the opt-in (ADR 111), by the bill of
  # materials its archive holds, as fledge build holds each app to it
  # (Fledge::DefaultContents).
  def self.check_default(runtimes, version)
    [*Fledge::Platform.names, *Fledge::MobilePlatform.names].each do |platform|
      name = Fledge::Runtimes.file_name(platform, version:)
      fault = Fledge::DefaultContents.fault(Fledge::Sbom.of_archive(File.join(runtimes, name)))
      raise OptInOnly, "#{name} #{fault}, and it is a default runtime, which every app may hold" if fault
    end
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
  runtimes, page, out, apps = ARGV
  abort "usage: ruby tasks/release_files.rb RUNTIMES PAGE OUT [APPS]" unless out
  begin
    puts ReleaseFiles.gather(runtimes:, page:, to: out, apps:)
  rescue ReleaseFiles::Mismatch, ReleaseFiles::OptInOnly => e
    abort "#{'::error::' if ENV['GITHUB_ACTIONS']}#{e.message}"
  end
end
