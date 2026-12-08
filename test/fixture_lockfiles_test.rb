# frozen_string_literal: true

require_relative "test_helper"

# Every fixture's Gemfile.lock holds the Bundler version that Fledge's
# Gemfile.lock holds, with the same checksum. No runtime's Ruby ships that
# Bundler, so a build of a fixture ships it, and takes its .gem file from
# where Fledge's setup installed it, among RubyGems' caches, instead of
# from RubyGems.org (setdef/Fledge#323).
class FixtureLockfilesTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  BUNDLER = /^  bundler \((?<version>[^)]+)\) sha256=(?<sha256>\h{64})\r?$/

  def test_every_fixture_locks_the_bundler_fledge_locks
    fledges = locked_bundler(File.join(ROOT, "Gemfile.lock"))
    lockfiles = Dir.glob(File.join(ROOT, "test", "fixtures", "*", "Gemfile.lock"))
    refute_empty lockfiles

    others = lockfiles.to_h { |path| [path.delete_prefix("#{ROOT}/"), locked_bundler(path)] }.reject { |_, bundler| bundler == fledges }

    assert_empty others, "fixtures that lock another Bundler than Fledge's Gemfile.lock, #{fledges}"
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
