# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT-0
#++

# main.rb of the engine's project. Run the engine as:
#   Engine /path/to/game /path/to/output
require "fileutils"
require "tmpdir"

game, out = ARGV.map { |path| File.expand_path(path) }
abort "usage: Engine GAME OUTPUT" unless game && out

program = Gem.win_platform? ? "fledge.exe" : "fledge"
fledge = File.join(File.dirname(__dir__), "tools", "fledge", program)

# The gems that the engine runs on, each with its .gem file.
gems = Gem.loaded_specs.values.select { |gem| gem.name != "bundler" && File.file?(gem.cache_file) }
cache = File.join(game, "vendor", "cache")
FileUtils.mkdir_p(cache)
FileUtils.cp(gems.map(&:cache_file), cache)

# The game's Gemfile, which the game's developer can add gems to.
gemfile = File.join(game, "Gemfile")
pins = gems.map { |gem| "gem \"#{gem.name}\", \"#{gem.version}\"\n" }
engines = "source \"https://rubygems.org\"\n\n#{pins.sort.join}"
File.write(gemfile, engines) unless File.file?(gemfile)

# The SHA-256 of each of the engine's gems, as the engine's project has it.
sums = File.read(File.join(__dir__, "Gemfile.lock")).scan(/^  (\S+ \(\S+\)) (sha256=\h+)$/)
# A lockfile's text with those on their gems' lines, or with none, given names.
with_sums = lambda do |text, entries = sums|
  entries.reduce(text) { |done, (gem, sum)| done.sub(/^  #{Regexp.escape(gem)}( sha256=\h+)?$/) { "  #{gem} #{sum}".rstrip } }
end

# Bundler writes Gemfile.lock when it is missing, is older than the Gemfile, or
# lacks one of those SHA-256s, as after a run that stopped.
lockfile = File.join(game, "Gemfile.lock")
lock = File.file?(lockfile) ? File.read(lockfile) : ""
unless FileUtils.uptodate?(lockfile, [gemfile]) && lock == with_sums.(lock)
  alone = File.read(gemfile) == engines
  # Bundler stops at a signed .gem file when Gemfile.lock has the published SHA-256.
  without = with_sums.(lock, sums.map(&:first))
  File.write(lockfile, without) if alone && without != lock
  Dir.mktmpdir do |empty|
    env = { "BUNDLE_NO_BUILD_EXTENSION" => "1", "XDG_CACHE_HOME" => empty }
    system(env, fledge, "bundle", *(alone ? %w[install --local --no-cache] : %w[lock]), chdir: game, exception: true)
  end
  File.write(lockfile, with_sums.(File.read(lockfile)))
end

# What a build downloads, if the engine has it in its folder downloads, goes in
# the person's cache, so that the build needs no network.
downloads = File.join(__dir__, "downloads")
caches = ENV["XDG_CACHE_HOME"].to_s
caches = File.join(Dir.home, ".cache") if caches.empty?
Dir.glob("**/*", base: downloads).each do |path|
  file = File.join(downloads, path)
  kept = File.join(caches, "fledge", "runtimes", path)
  next if File.directory?(file) || File.file?(kept)

  FileUtils.mkdir_p(File.dirname(kept))
  FileUtils.cp(file, kept)
end

system(fledge, "build", "--out", out, game, exception: true)
