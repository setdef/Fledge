# frozen_string_literal: true

require_relative "test_helper"

# Every example's Gemfile.lock holds a checksum for the Bundler its
# BUNDLED WITH names. A runtime carries the Bundler its Ruby comes with
# (4.1.2 in the revision of Ruby's master that Outfit builds, and
# 4.1.0.beta2 in 4.1.0-preview1), and an app whose lockfile names
# another ships the lockfile's Bundler, for which fledge build requires
# a checksum. A lockfile written by a Ruby's own Bundler, a default gem,
# has none, and examples/lota_pop landed so; only the Windows legs said
# so, an hour after the push.
class ExamplesLockfilesTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def test_every_examples_lockfile_has_a_checksum_for_the_bundler_it_names
    lockfiles = Dir.glob(File.join(ROOT, "examples", "*", "Gemfile.lock"))
    refute_empty lockfiles

    missing = lockfiles.filter_map do |path|
      text = File.read(path)
      version = text[/^BUNDLED WITH\r?\n\s+(\S+)/, 1] or next
      relative = path.delete_prefix("#{ROOT}/")
      "#{relative}: bundler (#{version})" unless text.match?(/^  bundler \(#{Regexp.escape(version)}\) sha256=\h{64}\r?$/)
    end

    assert_empty missing, "lockfiles under examples/ with no checksum for their Bundler: run gem install bundler -v VERSION, " \
      "then bundle lock --add-checksums"
  end
end
