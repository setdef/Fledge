# frozen_string_literal: true

class RubySpec
  # A source archive that runtime/sources.yml pins by +url+ and SHA-256,
  # which a run downloads and unpacks into a new folder.
  module Pinned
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
