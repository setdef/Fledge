# frozen_string_literal: true

require "digest"
require "fileutils"
require_relative "../lib/fledge/archive"
require_relative "../lib/fledge/default_contents"
require_relative "../lib/fledge/mobile_platform"
require_relative "../lib/fledge/platform"
require_relative "../lib/fledge/runtimes"
require_relative "../lib/fledge/sbom"
require_relative "../lib/fledge/version"
require_relative "fledge_app"
require_relative "runtime_builder"
require_relative "winget_folder"

# The files a release of Fledge publishes, gathered from the CI run of the
# commit it releases into one folder: every runtime asset that run built,
# and the licensing page written from those runtimes
# (tasks/licensing_page.rb), which the tagged tree's copy may not yet
# match; and each desktop platform's Fledge app, as its archive and as
# the gem that Cutter's job pushes to RubyGems.org, with the one gem for
# the computers that Fledge has no build for. No example app is among them: a developer builds an example from its source. ci.yml's
# release-files job gathers them, and uploads the folder as the artifact that Cutter's
# release job publishes, with a SHA256SUMS that Cutter writes over all of
# them.
#
#   ruby tasks/release_files.rb RUNTIMES PAGE OUT [APPS]
#
# With APPS, which has a folder for each desktop platform with its Fledge
# app's archive and gems (tasks/fledge_app.rb), it gathers those too, as
# ci.yml does in a run Cutter releases from (issue 513).
#
# Nothing is gathered unless the run's files are exactly the ones a release
# publishes (RuntimeBuilder.release_assets), each kit among them, and the
# runtime of each kit (RuntimeBuilder.runtimes), which this checks and
# doesn't publish, so that a platform whose job uploaded nothing, or a
# stray file, stops the release before anything is published. Nor is it
# when a path in a Windows app would be too long for WinGet
# (WingetFolder). Every run for trunk gathers the runtimes, and an app only a
# run Cutter releases from, so the run of a commit that moves the Ruby
# answers for the paths a runtime brings to the app.
module ReleaseFiles
  # The files found are not exactly the ones a release publishes.
  class Mismatch < StandardError; end

  # A default runtime holds what only an app that opts in may.
  class OptInOnly < StandardError; end

  # Moves the files of a release of +version+ from the folder +runtimes+
  # into the folder +to+, copies the licensing page +page+ there under the
  # name the release gives it, and returns their names, sorted. Given the
  # folder +apps+, it moves each desktop platform's Fledge app there too,
  # as its archive (FledgeApp.archive) and its gem (FledgeApp.gem_file),
  # and one copy of the gem that every platform's build writes
  # (FledgeApp.no_build_gem_file). Raises Mismatch, and moves nothing,
  # unless each runtime and app is exactly what the release publishes,
  # OptInOnly when a default runtime holds what an app may only with the
  # opt-in, and WingetFolder::TooLong when WinGet couldn't remove a Windows
  # app.
  def self.gather(runtimes:, page:, to:, apps: nil, version: Fledge::VERSION)
    assets = RuntimeBuilder.release_assets(version:)
    exactly("runtimes", Dir.children(runtimes), assets + RuntimeBuilder.runtimes(version:))
    check_default(runtimes, version)
    Fledge::Platform.names.map { |name| Fledge::Platform.find(name) }.select(&:windows?).each { |platform| check_runtime_paths(runtimes, platform, version) }

    app_files = apps ? built_apps(apps, version) : [] # : Array[String]
    app_files.grep(/\.zip\z/).each { |path| WingetFolder.check(File.basename(path), zipped(path)) }
    FileUtils.mkdir_p(to)
    assets.each { |name| FileUtils.mv(File.join(runtimes, name), File.join(to, name)) }
    app_files.each { |path| FileUtils.mv(path, to) }
    FileUtils.cp(page, File.join(to, "fledge-#{version}-licensing.md"))
    Dir.children(to).sort
  end

  # The names of the files of Fledge's apps in a release of +version+.
  def self.app_files(version)
    platforms = Fledge::Platform.names.map { |name| Fledge::Platform.find(name) }
    [*platforms.flat_map { |platform| [FledgeApp.archive(platform), FledgeApp.gem_file(platform, version:)] }, FledgeApp.no_build_gem_file(version:)]
  end

  # The path of each file of a release of +version+ in the folders of
  # +apps+. Raises Mismatch unless they are the release's, and when two
  # platforms' builds wrote one file with other bytes.
  def self.built_apps(apps, version)
    built = Dir.glob("*/*", base: apps).sort.group_by { |path| File.basename(path) }
    exactly("Fledge apps", built.keys, app_files(version))
    built.map do |name, paths|
      copies = paths.map { |path| File.join(apps, path) }
      differing = copies.uniq { |path| Digest::SHA256.file(path).hexdigest }
      raise Mismatch, "#{name} differs between the builds of #{differing.map { |path| File.basename(File.dirname(path)) }.join(' and ')}" if differing.size > 1

      copies.fetch(0)
    end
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

  # Raises WingetFolder::TooLong when a file of +platform+'s runtime in the folder
  # +runtimes+ would have too long a path in Fledge's app, whose folder has
  # the runtime's files but its tools.
  def self.check_runtime_paths(runtimes, platform, version)
    name = Fledge::Runtimes.file_name(platform, version:)
    files = Fledge::Archive.names(File.join(runtimes, name)).map { |path| path.partition("/").last }
    WingetFolder.check(name, files.reject { |path| path.start_with?("tools/") }.map { |path| "fledge-#{platform}/#{path}" })
  end

  # The names in the .zip file +archive+.
  def self.zipped(archive)
    require "zip"
    Zip::File.open(archive) { |zip| zip.map(&:name) }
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
  rescue ReleaseFiles::Mismatch, ReleaseFiles::OptInOnly, WingetFolder::TooLong => e
    abort "#{'::error::' if ENV['GITHUB_ACTIONS']}#{e.message}"
  end
end
