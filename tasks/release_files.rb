# frozen_string_literal: true

require "fileutils"
require_relative "runtime_builder"
require_relative "release_examples"

# The files a release of Fledge publishes, gathered from the CI run of the
# commit it releases into one folder: every runtime asset that run built,
# every example app it built and delivered, and the gem built from the
# commit. ci.yml's release-files job gathers them, and uploads the folder
# as the artifact that Cutter's release job publishes, with a SHA256SUMS
# that Cutter writes over all of them.
#
#   ruby tasks/release_files.rb RUNTIMES EXAMPLES GEM OUT
#
# Nothing is gathered unless the runtimes are exactly the ones this
# commit's Fledge downloads (RuntimeBuilder.release_assets), the examples
# exactly the ones ReleaseExamples names, and the gem this version's, so
# that a platform whose job uploaded nothing, or a stray file, stops the
# release before anything is published.
module ReleaseFiles
  # The files found are not exactly the ones a release publishes.
  class Mismatch < StandardError; end

  # Moves the files of a release of +version+ from the folders +runtimes+
  # and +examples+, and the file +gem+, into the folder +to+, and returns
  # their names, sorted. Raises Mismatch, and moves nothing, unless each
  # is exactly what the release publishes.
  def self.gather(runtimes:, examples:, gem:, to:, version: Fledge::VERSION, root: ReleaseExamples::ROOT)
    exactly("runtimes", Dir.children(runtimes), RuntimeBuilder.release_assets(version:))
    begin
      ReleaseExamples.check(examples, version:, root:)
    rescue ReleaseExamples::Mismatch => e
      raise Mismatch, e.message
    end
    raise Mismatch, "#{gem} is not fledge-#{version}.gem" unless File.basename(gem) == "fledge-#{version}.gem"

    FileUtils.mkdir_p(to)
    sources = Dir.children(runtimes).map { |name| File.join(runtimes, name) } +
      Dir.children(examples).map { |name| File.join(examples, name) } + [gem]
    sources.each { |path| FileUtils.mv(path, File.join(to, File.basename(path))) }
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
  runtimes, examples, gem, out = ARGV
  abort "usage: ruby tasks/release_files.rb RUNTIMES EXAMPLES GEM OUT" unless out
  begin
    puts ReleaseFiles.gather(runtimes:, examples:, gem:, to: out)
  rescue ReleaseFiles::Mismatch => e
    abort "#{'::error::' if ENV['GITHUB_ACTIONS']}#{e.message}"
  end
end
