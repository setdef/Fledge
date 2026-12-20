# frozen_string_literal: true

require "yaml"
require_relative "test_helper"

# No fixture's Gemfile.lock locks a Bundler, so that a build of one ships
# the Bundler every runtime's Ruby ships, and a move of Outfit's rubies to
# a release with another Bundler leaves every fixture as it is. Only
# test/fixtures/bundled_with locks one, to test that a build ships the
# locked Bundler, and keeps its .gem file in vendor/cache, where no server
# is asked for it. Fledge's own Gemfile.lock locks the Bundler of Outfit's
# rubies, which a move of them rewrites (tasks/pin_move.rb).
#
# Every Gemfile and Gemfile.lock of a fixture names a gem server only by
# the host no name server answers for. A fixture that named RubyGems.org,
# even with no gem locked from it, would let a bundle command reach the
# internet, where a third party's server could turn a check red
# (setdef/Fledge#307, requirement 30).
class FixtureLockfilesTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  NO_SERVER = "https://gems.fledge.invalid"
  SERVER = %r{^\s*(?:source\s+["']|remote:\s+)(https?://[^/"'\s]+)}
  BUNDLER = /^  bundler \((?<version>[^)]+)\) sha256=(?<sha256>\h{64})\r?$/
  # The fixture that locks a Bundler no runtime ships.
  OTHER_BUNDLER = "test/fixtures/bundled_with/Gemfile.lock"

  # The Bundler every desktop runtime holds is the one runtime/sources.yml
  # records for Outfit's rubies.
  def test_fledge_locks_the_bundler_the_runtimes_ship
    shipped = YAML.safe_load_file(File.join(ROOT, "runtime", "sources.yml")).dig("outfit-ruby-source", "bundler")

    assert_equal shipped, locked_bundler(File.join(ROOT, "Gemfile.lock"))[/\Abundler (\S+) /, 1]
  end

  def test_every_fixture_but_one_locks_no_bundler
    lockfiles = Dir.glob(File.join(ROOT, "test", "fixtures", "*", "Gemfile.lock"))
    refute_empty lockfiles

    locking = lockfiles.map { |path| path.delete_prefix("#{ROOT}/") }.select { |path| locks_bundler?(File.read(File.join(ROOT, path))) }

    assert_equal [OTHER_BUNDLER], locking, "fixtures whose Gemfile.lock has a BUNDLED WITH or a checksum for bundler"
  end

  def test_the_fixture_that_locks_another_bundler_keeps_its_gem_file
    path = File.join(ROOT, OTHER_BUNDLER)
    bundler = locked_bundler(path)
    version, sum = bundler.match(/\Abundler (\S+) sha256=(\h{64})\z/).captures
    gem = File.join(File.dirname(path), "vendor", "cache", "bundler-#{version}.gem")

    assert_equal sum, Digest::SHA256.file(gem).hexdigest
  end

  def test_no_fixture_names_a_gem_server_a_name_server_answers_for
    files = Dir.glob(File.join(ROOT, "test", "fixtures", "*", "{Gemfile,Gemfile.lock}"))
    refute_empty files

    servers = files.flat_map do |path|
      File.read(path).scan(SERVER).flatten.map { |server| [path.delete_prefix("#{ROOT}/"), server] }
    end

    assert_empty servers.reject { |_, server| server == NO_SERVER }, "fixtures that name a gem server other than #{NO_SERVER}"
  end

  # Whether +lockfile+, a Gemfile.lock's text, names a Bundler under
  # BUNDLED WITH or in its CHECKSUMS.
  private def locks_bundler?(lockfile)
    lockfile.match?(/^BUNDLED WITH\r?$/) || lockfile.match?(BUNDLER)
  end

  # The version under BUNDLED WITH in the lockfile at +path+, and the
  # SHA-256 its CHECKSUMS give that version.
  private def locked_bundler(path)
    text = File.read(path)
    version = text[/^BUNDLED WITH\r?\n\s+(\S+)/, 1]
    sum = text.scan(BUNDLER).find { |each, _| each == version }&.last
    "bundler #{version} sha256=#{sum}"
  end
end
