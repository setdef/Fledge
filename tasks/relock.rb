# frozen_string_literal: true

# A gem's lines in a Gemfile.lock and a Gemfile, moved from the version
# they lock to another: the fixtures the checks build (CarriedGems), and
# the examples the pin watch's move of outfit writes.
module Relock
  # A gem's lockfile line in a list of specs, which sits four spaces in.
  SPEC = /^    (?<name>[\w.-]+) \((?<version>\d[\w.]*)\)$/

  # The version of each gem the lockfile +text+ locks, by the gem's name.
  def self.locked(text) = text.scan(SPEC).to_h

  # +text+, a Gemfile.lock, with +name+ at +version+ where it was at
  # +locked+: in its specs, its dependencies, and its checksums, whose new
  # SHA-256 the block returns when there is one to write.
  def self.lockfile(text, name, locked, version)
    gem = "#{Regexp.escape(name)} \\("
    text = text.gsub(/^(    #{gem})#{Regexp.escape(locked)}(\))$/, "\\1#{version}\\2")
      .gsub(/^(  #{gem}= )#{Regexp.escape(locked)}(\))$/, "\\1#{version}\\2")
    text.gsub(/^(  #{gem})#{Regexp.escape(locked)}(\) sha256=)\h+$/) { "#{Regexp.last_match(1)}#{version}#{Regexp.last_match(2)}#{yield}" }
  end

  # +text+, a Gemfile, with +name+ at +version+ where it pins +locked+.
  def self.gemfile(text, name, locked, version)
    text.sub(/^(\s*gem "#{Regexp.escape(name)}", ")#{Regexp.escape(locked)}(")/, "\\1#{version}\\2")
  end
end
