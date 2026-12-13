# frozen_string_literal: true

require "yaml"

class RubySpec
  # The specs a run takes: ruby/spec and MSpec as they are in the source
  # of the Ruby the app's ruby was built from, where Ruby's maintainers
  # keep them at the revisions they synced for that Ruby (spec/ruby and
  # spec/mspec). A specification of another revision fails examples that
  # the revision's own Ruby passes, or passes ones it should fail, so the
  # run takes no others, and the pin of the Ruby moves them.
  #
  # Where the platform's ruby is Outfit's, that source is the pin beside
  # Outfit's (outfit-ruby-source in runtime/sources.yml), the revision of
  # Ruby's master that Outfit's release was built from. Where Fledge builds
  # the ruby, as it does for the phones, it is the tarball of the release
  # that the ruby's pin names.
  #
  # +revision+ is the revision of Ruby the source is, as RUBY_DESCRIPTION
  # names it, or nil for a release's tarball, which holds it in its
  # revision.h (#revision_in).
  class Specs < Data.define(:url, :sha256, :revision)
    SOURCES = File.expand_path("../../runtime/sources.yml", __dir__)

    # The source of the specs for the platform named +platform+ (a
    # desktop platform's name, or "ios" or "android"): Outfit's, where the
    # ruby pin says build: outfit, and otherwise the tarball of the release
    # the phone's ruby is built from (mobile in runtime/sources.yml).
    def self.for(platform, sources: YAML.safe_load_file(SOURCES))
      if sources.dig("ruby", "platforms", platform, "build") == "outfit"
        from(sources.fetch("outfit-ruby-source"), revision: sources.dig("outfit-ruby-source", "revision"))
      else
        from(sources.fetch("mobile").fetch("ruby-#{platform}"))
      end
    end

    def self.from(pin, revision: nil)
      new(url: pin.fetch("url"), sha256: pin.fetch("sha256"), revision:)
    end

    # The host GitHub's archive URL redirects to, which serves the same
    # bytes, for a source GitHub archives; none for any other.
    def mirrors
      match = url.match(%r{\Ahttps://github\.com/(?<repository>[^/]+/[^/]+)/archive/(?<ref>[^/]+)\.tar\.gz\z})
      match ? ["https://codeload.github.com/#{match[:repository]}/tar.gz/#{match[:ref]}"] : []
    end

    # The folder of the source in +unpacked+, the folder the archive was
    # unpacked into: the one folder it holds.
    def folder_in(unpacked)
      folders = Dir.children(unpacked).map { |name| File.join(unpacked, name) }.select { |path| File.directory?(path) }
      raise "#{url} holds #{folders.size} folders, not one" unless folders.one?

      folders.first
    end

    # The revision of the source in +folder+: the one the pin names, or the
    # release's own, which its revision.h holds.
    def revision_in(folder)
      return revision if revision

      File.read(File.join(folder, "revision.h"))[/^#define RUBY_REVISION "(\h+)"$/, 1] or raise "#{folder}/revision.h names no revision of Ruby"
    end
  end
end
