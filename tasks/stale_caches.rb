# frozen_string_literal: true

require_relative "ci_plan"
require_relative "github_api"

# The repository's Actions caches that no workflow step reads any more,
# and their deletion (issue 307, requirements 8 and 21).
#
# GitHub keeps 10 GiB of caches for a repository, and evicts the least
# recently used entry once a new one passes that. An entry no step can
# write any more, after a key or a job changed, would stay until then and
# push out entries the steps still restore. So would an older entry of a
# step whose key names the files it holds: a step restores the newest by
# its prefix, and the older ones only take room.
#
# Each kind of entry a step saves is a FAMILIES prefix, and the rest of
# its key names its slot, the step and platform it is for, and then what
# it holds. An entry is stale when its key starts with no prefix, or when
# a newer entry of the same family, slot, and branch exists.
#
#   ruby tasks/stale_caches.rb
#
# deletes each stale entry and says which on standard output. It reads
# GITHUB_REPOSITORY, GITHUB_API_URL, and GH_TOKEN, whose token needs
# actions: write.
class StaleCaches
  # ci.yml's legs, whose names a leg's own entries carry.
  LEGS = CIPlan::LEGS.keys.map { |leg| Regexp.escape(leg) }.join("|")

  # The Ruby a bundle was installed with, as a step writes it into a key
  # (RUBY_VERSION, RUBY_REVISION, and RUBY_PLATFORM), then the digest of
  # the files that decide the gems.
  BUNDLE = /\d[\w.]*-\h{40}-[\w.]+(?:-[\w.]+)*-\h{64}\z/

  # Each prefix a step's key starts with, and what of the rest of the key
  # names its slot. The rest is held to the shape a step writes, so that
  # an entry whose key a change left unwritable counts as unknown even
  # when it is the newest of its slot. A test (test/stale_caches_test.rb)
  # fails when a workflow saves an entry under a key no family matches.
  FAMILIES = {
    # ci.yml's and fast.yml's installed bundle on Windows, by processor.
    # Its key names no runner image, since the Ruby is mise.toml's. It
    # comes before the prefix the other systems share.
    "gems-Windows-" => /\A(?<slot>[^-]+)-#{BUNDLE.source}/,
    # The same on Linux and macOS, by system, processor, and image, then
    # the image's version.
    "gems-" => /\A(?!Windows-)(?<slot>[^-]+-[^-]+-[^-]+)-[\w.]+(?:-[\w.]+)*?-#{BUNDLE.source}/,
    # A leg's pinned downloads, and the Rubies its runtimes compiled.
    "downloads-" => /\A(?<slot>#{LEGS})-files-\h*\z/o,
    "built-rubies-" => /\A(?<slot>#{LEGS})-files-\h*\z/o,
    # ruby-spec.yml's downloads, by platform.
    "ruby-spec-downloads-" => /\A(?<slot>[\w-]+?)-files-\h*\z/,
    # The Android projects' Gradle dependencies, by system, for one
    # release of the Android Gradle plugin and of Gradle.
    "gradle-dependencies-" => /\A(?<slot>Linux|macOS|Windows)-agp-[\w.]+-gradle-[\w.]+-\h{64}\z/,
    # installed.yml's Gradle modules, by system.
    "gradle-modules-" => /\A(?<slot>Linux|macOS|Windows)-agp-[\w.]+-\h{64}\z/,
    # SDL3 for iOS, which test/fixtures/sdl_phone links, built with the
    # pinned Xcode.
    "sdl3-ios-" => /\A(?<slot>)xcode-[\d.]+-\h{64}\z/,
  }.freeze

  # +github+ answers +all+ and +delete+ as GitHubAPI does.
  def initialize(github:)
    @github = github
  end

  # The entries, as GitHub's API lists them, that are stale among
  # +caches+.
  def self.stale(caches)
    live = caches.group_by { |cache| slot(cache.fetch("key"))&.then { |slot| [slot, cache.fetch("ref")] } }
    unknown = live.delete(nil) || []
    unknown + live.values.flat_map { |entries| entries.sort_by { |cache| cache.fetch("created_at") }[0...-1] }
  end

  # The family and slot of the entry keyed +key+, or nil when no step
  # writes such a key.
  def self.slot(key)
    FAMILIES.each do |prefix, rest|
      found = key.start_with?(prefix) && rest.match(key.delete_prefix(prefix))
      return [prefix, found[:slot]] if found
    end
    nil
  end

  # Deletes every stale entry of the repository's caches, and returns
  # their keys.
  def prune
    self.class.stale(@github.all("actions/caches", "actions_caches")).map do |cache|
      @github.delete("actions/caches/#{cache.fetch('id')}")
      "#{cache.fetch('key')} (#{cache.fetch('ref')}, #{cache.fetch('size_in_bytes')} bytes)"
    end
  end
end

if $PROGRAM_NAME == __FILE__
  github = GitHubAPI.new(repository: ENV.fetch("GITHUB_REPOSITORY"), token: ENV["GH_TOKEN"] || ENV.fetch("GITHUB_TOKEN"),
    api: ENV.fetch("GITHUB_API_URL", "https://api.github.com"))
  deleted = StaleCaches.new(github:).prune
  puts(deleted.empty? ? "No cache entry is stale" : deleted.map { |entry| "Deleted #{entry}" })
end
