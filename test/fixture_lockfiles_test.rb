# frozen_string_literal: true

require_relative "test_helper"

# Every fixture's Gemfile.lock holds the Bundler version that Fledge's
# Gemfile.lock holds, with the same checksum. No runtime's Ruby ships that
# Bundler, so a build of a fixture ships it, and takes its .gem file from
# where Fledge's setup installed it, among RubyGems' caches, instead of
# from RubyGems.org (setdef/Fledge#323).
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

  def test_every_fixture_locks_the_bundler_fledge_locks
    fledges = locked_bundler(File.join(ROOT, "Gemfile.lock"))
    lockfiles = Dir.glob(File.join(ROOT, "test", "fixtures", "*", "Gemfile.lock"))
    refute_empty lockfiles

    others = lockfiles.to_h { |path| [path.delete_prefix("#{ROOT}/"), locked_bundler(path)] }.reject { |_, bundler| bundler == fledges }

    assert_empty others, "fixtures that lock another Bundler than Fledge's Gemfile.lock, #{fledges}"
  end

  def test_no_fixture_names_a_gem_server_a_name_server_answers_for
    files = Dir.glob(File.join(ROOT, "test", "fixtures", "*", "{Gemfile,Gemfile.lock}"))
    refute_empty files

    servers = files.flat_map do |path|
      File.read(path).scan(SERVER).flatten.map { |server| [path.delete_prefix("#{ROOT}/"), server] }
    end

    assert_empty servers.reject { |_, server| server == NO_SERVER }, "fixtures that name a gem server other than #{NO_SERVER}"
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
