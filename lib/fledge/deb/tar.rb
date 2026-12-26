# frozen_string_literal: true

require_relative "../archive/tar_gz_writer"

module Fledge
  module Deb
    # Writes one of a .deb's two tars as dpkg reads it (deb(5)): a long name
    # or link target in GNU's records, since dpkg refuses the pax headers of
    # Fledge's archives, root as every entry's owner, and a gzip header that
    # records neither the time nor the system of the computer that writes it.
    class Tar < Archive::TarGzWriter # :nodoc:
      # A writer of the tar at +path+, whose gzip header records +time+.
      def initialize(path, time:)
        super(path)
        @time = time
      end

      def write(members)
        super
        # The gzip header's byte for the system that wrote it (RFC 1952), as
        # Unix, which Windows' zlib would not give.
        File.open(@path, "r+b") do |io|
          io.seek(9)
          io.write("\x03".b)
        end
      end

      private def start(gzip)
        gzip.mtime = @time
      end

      private def owner
        "root"
      end

      private def extend_header(io, member, name, split)
        link = member.link.b
        long(io, "K", link, member) if link.bytesize > 100
        long(io, "L", name, member) unless split
      end

      # GNU's record that gives the next header's name (L) or link target
      # (K), ended by a zero byte.
      private def long(io, flag, value, member)
        data = "#{value}\0".b
        io.write(Gem::Package::TarHeader.new(name: "././@LongLink", prefix: "".b, mode: 0o644, size: data.bytesize, mtime: member.time,
          typeflag: flag, uname: owner, gname: owner).to_s)
        io.write(data, "\0" * (-data.bytesize % 512))
      end
    end
  end
end
