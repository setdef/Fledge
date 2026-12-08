# frozen_string_literal: true

require "rubygems"
require_relative "../lib/fledge/gem_fetcher"
require_relative "../lib/fledge/locked_gem"

# The gems the builds of test/integration/built_app_test.rb take from
# RubyGems.org, rather than from the fixture's vendor/cache, fetched
# before the integration tests start (rake test:gems, which rake
# test:integration and rake test:all run first)
# into a cache folder of the checkout, so that no test reaches the
# internet: the test gives each build this folder as its cache
# (XDG_CACHE_HOME), where Fledge::GemFetcher finds them, and a proxy at a
# port no server listens on.
#
# A build takes, of each gem, the build for its platform or the source
# build, which it takes when the precompiled one does not admit the
# runtime's Ruby. Which of these a build takes depends on the runtime, so
# this fetches every gem each lockfile's CHECKSUMS lists that is built
# for any platform or for this computer's: a few megabytes more than
# any one build takes, and never a gem it lacks. Fledge::GemFetcher
# checks each file against its checksum, and downloads only what the
# cache does not hold yet.
#
# A fixture locks the Bundler that Fledge locks, which no runtime's Ruby
# ships (test/fixture_lockfiles_test.rb), and a build takes it from where
# Fledge's setup installed it, among RubyGems' caches, so this fetches no
# Bundler.
class TestGems
  ROOT = File.expand_path("..", __dir__)
  # The cache folder the tests' builds get as XDG_CACHE_HOME; Fledge
  # keeps gems in its fledge/gems.
  CACHE = File.join(ROOT, "tmp", "cache")
  # The lockfiles of the fixtures test/integration/built_app_test.rb
  # builds that lock a gem from RubyGems.org.
  LOCKFILES = %w[raylib].map { |name| File.join(ROOT, "test", "fixtures", name, "Gemfile.lock") }.freeze
  # Where each of these lockfiles' gems comes from.
  REMOTE = "https://rubygems.org/"
  # A line of a lockfile's CHECKSUMS section: the gem's name, version,
  # and platform, if it has one, as Bundler writes a locked gem's name,
  # and its SHA-256.
  CHECKSUM = /^  (?<name>\S+) \((?<version>[^)-]+)(?:-(?<platform>[^)]+))?\) sha256=(?<sha256>\h{64})$/

  # +lockfiles+ are the lockfiles to read, +platform+ this computer's
  # (a Gem::Platform), and +fetcher+ what finds or downloads each gem.
  def initialize(lockfiles: LOCKFILES, platform: Gem::Platform.local,
    fetcher: Fledge::GemFetcher.new(cache: File.join(CACHE, "fledge", "gems"), project: CACHE, gem_path: [], log: $stderr)
  )
    @lockfiles = lockfiles
    @platform = platform
    @fetcher = fetcher
  end

  # Fetches every gem, and returns each one's path.
  def fetch
    gems.map { |gem| @fetcher.fetch(gem) }
  end

  # The Fledge::LockedGem of each gem to fetch, each once.
  private def gems
    @lockfiles.flat_map { |path| checksums(File.read(path)).reject { |gem| supplied?(path, gem) } }.uniq.select { |gem| here?(gem.platform) }
  end

  # Whether the build finds +gem+ of +lockfile+ without a download: Bundler,
  # which Fledge's setup installed, or a gem the fixture keeps in its
  # vendor/cache, as it keeps the gems written for the tests
  # (tasks/fixture_gems.rb).
  private def supplied?(lockfile, gem) = gem.name == "bundler" || File.file?(File.join(File.dirname(lockfile), "vendor", "cache", gem.file_name))

  private def checksums(lockfile)
    section = lockfile[/^CHECKSUMS\n((?:  .*\n)*)/, 1].to_s
    section.scan(CHECKSUM).map do |name, version, platform, sha256|
      Fledge::LockedGem.new(name:, version:, platform: platform || "ruby", remote: REMOTE, sha256:, credentials: nil)
    end
  end

  # Whether a gem built for +platform+ installs on this computer, as
  # RubyGems decides it (Gem::Platform.match_gem?).
  private def here?(platform)
    platform == "ruby" || Gem::Platform.new(platform) === @platform
  end
end
