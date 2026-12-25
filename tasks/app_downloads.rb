# frozen_string_literal: true

require "bundler"
require_relative "extension_notices"

# What a build of Fledge's app (tasks/fledge_app.rb) would take from
# servers: the repositories of the gems Gemfile takes from git, which
# bundle install has cloned, and the crates of the Rust gems, which #fetch
# downloads. CI builds the app in a test, whose result mustn't depend on
# whether a server answered (issue 614), so a job fetches the crates in a
# step of its own, and the build takes everything from this computer
# (#offline).
#
#   bundle exec ruby tasks/app_downloads.rb
#
# fetches the crates of this checkout's bundle. cargo tries a request that
# fails again (net.retry).
class AppDownloads
  # Those of the gems Gemfile.lock locks for the app, which Bundler has
  # installed.
  def self.of_the_bundle = new(gems: Bundler.definition.specs_for([:default]))

  # +gems+ are the app's specifications. +run+ runs git and cargo, and
  # +log+ is told of each download.
  def initialize(gems:, run: ExtensionNotices::RUN, log: $stderr)
    @gems = gems
    @run = run
    @log = log
  end

  # Downloads the crates of each Rust extension, those for other systems
  # too, since cargo metadata, which the app's notices come from, reads
  # them.
  def fetch
    @gems.flat_map { |gem| ExtensionNotices.rust_extensions(gem) }.each do |extension|
      @log.puts "Fetching the crates of #{extension.gem}"
      @run.call("cargo", "fetch", "--locked", "--manifest-path", extension.manifest)
    end
  end

  # Yields with git and cargo unable to reach a server, and returns what the
  # block does: git reads each gem's repository from a copy, in the folder
  # +into+, of what Bundler's cache holds of it, and cargo is offline.
  def offline(into)
    variables = redirects(repositories(into)).merge("GIT_ALLOW_PROTOCOL" => "file", "CARGO_NET_OFFLINE" => "true")
    before = variables.keys.to_h { |name| [name, ENV.fetch(name, nil)] }
    begin
      ENV.update(variables)
      yield
    ensure
      ENV.update(before)
    end
  end

  # A bare repository in +into+ for each that gems come from, by its URI,
  # with each locked revision as a tag. git can't clone a revision out of
  # Bundler's cache itself, a shallow clone that keeps each under a ref
  # that a clone leaves behind.
  private def repositories(into)
    sources = @gems.map(&:source).select { |source| source.respond_to?(:revision) }
    sources.group_by(&:uri).each_with_index.to_h do |(uri, locked), index|
      repository = File.join(into, "#{index}.git")
      @run.call("git", "init", "--quiet", "--bare", repository)
      locked.uniq(&:revision).each do |source|
        @run.call("git", "-C", repository, "fetch", "--quiet", "--update-shallow", source.cache_path.to_s,
          "+#{source.revision}:refs/tags/#{source.revision}")
      end
      [uri, repository]
    end
  end

  # The variables that have git read each of +repositories+ where it would
  # ask its URI (url.<base>.insteadOf), after any the environment has.
  private def redirects(repositories)
    first = ENV.fetch("GIT_CONFIG_COUNT", "0").to_i
    settings = repositories.each_with_index.map do |(uri, repository), index|
      { "GIT_CONFIG_KEY_#{first + index}" => "url.#{repository}.insteadOf", "GIT_CONFIG_VALUE_#{first + index}" => uri }
    end
    settings.reduce({ "GIT_CONFIG_COUNT" => (first + repositories.size).to_s }, :merge)
  end
end

AppDownloads.of_the_bundle.fetch if $PROGRAM_NAME == __FILE__
