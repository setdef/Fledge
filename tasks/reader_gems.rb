# frozen_string_literal: true

require "fileutils"
require "rubygems/package"
require "tmpdir"
require_relative "download_cache"

# The gems that reading a compiled file takes, elftools, what it needs, and
# ruby-macho,
# for a runtime's build and the license audit, which run in a Ruby with no
# gems. Each is the .gem file of rubygems.org at the version and SHA-256
# that Gemfile.lock gives. Nothing of them reaches a runtime or its license
# record (docs/contributors/design/runtimes.md).
module ReaderGems
  LOCKFILE = File.expand_path("../Gemfile.lock", __dir__)

  NAMES = %w[elftools bindata ruby-macho].freeze

  # A gem as a lockfile locks it.
  Locked = Data.define(:name, :version, :sha256) do
    def url = "https://rubygems.org/downloads/#{name}-#{version}.gem"

    # Whether +specs+ (Gem.loaded_specs) has this version activated, as
    # Bundler has every gem of its lockfile.
    def activated_in?(specs) = specs[name]&.version.to_s == version
  end

  # Each of NAMES as +text+, a Gemfile.lock's, locks it, from its
  # CHECKSUMS section.
  def self.locked(text = File.read(LOCKFILE))
    NAMES.map do |name|
      found = text.match(/^  #{name} \(([^)]+)\) sha256=(\h{64})$/) or raise "Gemfile.lock lists no SHA-256 for #{name}"
      Locked.new(name, found[1].to_s, found[2].to_s)
    end
  end

  # A process's load path, to which gems are added from their .gem files:
  # each is fetched as a runtime's other inputs are (DownloadCache) and
  # unpacked once, in a temporary folder that goes with the process.
  class LoadPath
    @unpacked = {}

    class << self
      # The folders to load each gem from that this process has unpacked.
      attr_reader :unpacked
    end

    def initialize(downloads: DownloadCache.new, loaded: Gem.loaded_specs, folders: $LOAD_PATH)
      @downloads = downloads
      @loaded = loaded
      @folders = folders
    end

    # Puts first on the load path each of +gems+ that isn't activated.
    def add(gems = ReaderGems.locked)
      gems.reject { |gem| gem.activated_in?(@loaded) }.each do |gem|
        found = (LoadPath.unpacked[gem] ||= unpack(gem))
        @folders.unshift(*(found - @folders))
      end
    end

    private def unpack(gem)
      package = Gem::Package.new(@downloads.fetch(gem.url, gem.sha256))
      into = Dir.mktmpdir("fledge-reader-gem")
      at_exit { FileUtils.rm_rf(into) }
      package.extract_files(into)
      package.spec.require_paths.map { |path| File.join(into, path) }
    end
  end
end
