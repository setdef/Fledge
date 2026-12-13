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
  # That source is the pin beside Outfit's (outfit-ruby-source in
  # runtime/sources.yml), the revision of Ruby's master that Outfit's
  # release was built from, which every platform's ruby is.
  #
  # +revision+ is the revision of Ruby the source is, as RUBY_DESCRIPTION
  # names it.
  class Specs < Data.define(:url, :sha256, :revision)
    SOURCES = File.expand_path("../../runtime/sources.yml", __dir__)

    # The source of the specs, from +sources+ (runtime/sources.yml).
    def self.for(sources: YAML.safe_load_file(SOURCES))
      pin = sources.fetch("outfit-ruby-source")
      new(url: pin.fetch("url"), sha256: pin.fetch("sha256"), revision: pin.fetch("revision"))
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
  end
end
