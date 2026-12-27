# frozen_string_literal: true

require "digest"
require "zlib"
require_relative "../error"
require_relative "cpio"

module Fledge
  module Rpm
    # The files of an .rpm, written: a cpio archive, which rpm's
    # docs/manual/format_v4.md asks for, compressed with gzip, which records
    # neither the system nor the time of the computer that writes it.
    # +digests+ has the SHA-256 of each file, by its member's name, and
    # +size+ is how many bytes the archive has before it is compressed.
    class Payload < Data.define(:digests, :size) # :nodoc:
      # The kind of file that a mode's high bits say.
      KINDS = { directory: 0o040000, file: 0o100000, symlink: 0o120000 }.freeze

      # Writes +members+, in their order, to +path+, whose gzip header
      # records +time+.
      def self.write(path, members, time:)
        digests = {} # : Hash[String, String]
        size = 0
        Zlib::GzipWriter.open(path) do |gzip|
          gzip.mtime = time
          archive = Cpio.new(gzip)
          members.each.with_index(1) { |member, number| add(archive, member, number, digests) }
          archive.close
          size = archive.size
        end
        # The gzip header's byte for the system that wrote it (RFC 1952), as
        # Unix, which Windows' zlib would not give.
        File.open(path, "r+b") do |io|
          io.seek(9)
          io.write("\x03".b)
        end
        new(digests:, size:)
      end

      # The mode that both the archive and the package's header give
      # +member+, one of LinuxPackage::Tree's.
      def self.mode(member)
        KINDS.fetch(member.type) | member.mode
      end

      # A link's bytes are its target.
      private_class_method def self.add(archive, member, number, digests) # :nodoc:
        name, link = member.name, member.link.b
        file = member.type == :file
        archive.add(name, mode: mode(member), number:, size: file ? member.size : link.bytesize, time: member.time) do |io|
          next io.write(link) unless file

          digests[name] = copy(member, io)
        end
      end

      # Writes the bytes of the file +member+ into +io+, and returns their
      # SHA-256.
      private_class_method def self.copy(member, io) # :nodoc:
        digest = Digest::SHA256.new
        written = 0
        File.open(member.source, "rb") do |source|
          while (bytes = source.read(1 << 20))
            digest << bytes
            written += io.write(bytes)
          end
        end
        raise Error, "#{member.source} changed while the .rpm was written" unless written == member.size

        digest.hexdigest
      end
    end
  end
end
