# frozen_string_literal: true

# Downloads into the download cache (DownloadCache.folder) the file of
# each Ubuntu 22.04 package runtime/sources.yml pins for PLATFORM
# (ubuntu-jammy-packages), each checked against its SHA-256, and prints
# where each is below the cache, one a line, in the pins' order.
#
#   ruby .github/scripts/ubuntu-packages.rb PLATFORM
#
# Each file comes from the pool of PLATFORM's archive, which serves a
# build for a while after a newer one replaces it, or else from
# Launchpad's copy (kept), which serves every build Ubuntu has published.
# Exits nonzero, printing nothing on standard output, when neither serves
# a file. It runs the computer's own Ruby, as .github/scripts/ruby-archive.sh
# does before any Ruby of Fledge's is set up.
require "yaml"
require_relative "../../tasks/download_cache"

platform = ARGV.fetch(0) { abort "usage: ubuntu-packages.rb PLATFORM" }
set = YAML.safe_load_file(File.expand_path("../../runtime/sources.yml", __dir__)).fetch("ubuntu-jammy-packages")
archive = set.fetch("archives").fetch(platform) { abort "runtime/sources.yml pins no Ubuntu packages for #{platform}" }
out = $stdout
$stdout = $stderr
cache = DownloadCache.new
begin
  paths = set.fetch("packages").fetch(platform).map do |path, sha256|
    name = File.basename(path)
    cache.fetch("#{archive}/#{path}", sha256, mirrors: ["#{set.fetch('kept')}/#{name}"])
    File.join(sha256, name)
  end
rescue Fledge::Error => e
  abort "ubuntu-packages: #{e.message}"
end
out.puts paths
