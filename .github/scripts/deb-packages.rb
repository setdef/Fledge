# frozen_string_literal: true

# Downloads into the download cache (DownloadCache.folder) the file of
# each Debian package the set SET of runtime/sources.yml pins for
# PLATFORM (such as ubuntu-jammy-packages), each checked against its
# SHA-256, and prints where each is below the cache, one a line, in the
# pins' order.
#
#   ruby .github/scripts/deb-packages.rb SET PLATFORM
#
# Each file comes from the pool of PLATFORM's archive, which serves a
# build for a while after a newer one replaces it, or else from the
# copy the set keeps, which serves every build the distribution has
# published: at a file's name below +kept+ (Launchpad's), or at its pool
# path below +kept-pool+ (snapshot.debian.org's dated archive).
# Exits nonzero, printing nothing on standard output, when neither serves
# a file. It runs the computer's own Ruby, as .github/scripts/ruby-archive.sh
# does before any Ruby of Fledge's is set up.
require "yaml"
require_relative "../../tasks/download_cache"

set_name, platform = ARGV.values_at(0, 1)
abort "usage: deb-packages.rb SET PLATFORM" unless set_name && platform
set = YAML.safe_load_file(File.expand_path("../../runtime/sources.yml", __dir__)).fetch(set_name) { abort "runtime/sources.yml pins no set #{set_name}" }
archive = set.fetch("archives").fetch(platform) { abort "runtime/sources.yml pins no #{set_name} for #{platform}" }
out = $stdout
$stdout = $stderr
cache = DownloadCache.new
begin
  paths = set.fetch("packages").fetch(platform).map do |path, sha256|
    name = File.basename(path)
    kept = set.key?("kept") ? "#{set.fetch('kept')}/#{name}" : "#{set.fetch('kept-pool')}/#{path}"
    cache.fetch("#{archive}/#{path}", sha256, mirrors: [kept])
    File.join(sha256, name)
  end
rescue Fledge::Error => e
  abort "deb-packages: #{e.message}"
end
out.puts paths
