# frozen_string_literal: true

require "rubygems"
require "rubygems/package"
require "zlib"
require_relative "../error"
require_relative "ustar_name"

module Fledge
  module Archive
    # Writes a <tt>.tar.gz</tt> of Members, with user and group 0 and no
    # names for either, so that it records no account of the computer that
    # packs it. A name or a link target that a ustar header can't hold, or
    # that is not ASCII, goes in a pax header before it (POSIX.1-2001, "pax
    # Extended Header"), which GNU tar, bsdtar, and BusyBox's tar read. It
    # reads one file at a time, a piece at a time, so no file's size adds to
    # the memory it takes, which grows only with the number of members.
    class TarGzWriter # :nodoc:
      # The most bytes the 11 octal digits of a header's size count.
      SIZE_LIMIT = (8 ** 11) - 1

      # A header with no flag is a file's.
      TYPEFLAGS = { directory: "5", symlink: "2" }.freeze

      def initialize(path)
        @path = path
      end

      def write(members)
        Zlib::GzipWriter.open(@path) do |gzip|
          start(gzip)
          members.each { |member| add(gzip, member) }
          gzip.write("\0" * 1024)
        end
      end

      # Sets what the gzip header records, before anything is written.
      private def start(gzip)
      end

      # The name of the user and group that own each member: none, beside
      # their number 0.
      private def owner
        ""
      end

      private def add(io, member)
        name = member.name.b
        name += "/" if member.type == :directory
        raise Error, "#{member.source} is too large for a .tar.gz, whose files are under 8 GiB" if member.size > SIZE_LIMIT

        split = UstarName.split(name)
        extend_header(io, member, name, split)
        short, prefix = split || [name.byteslice(0, 100).to_s, "".b]
        io.write(Gem::Package::TarHeader.new(name: short, prefix:, mode: member.mode, size: member.size, mtime: member.time,
          typeflag: TYPEFLAGS[member.type], linkname: member.link.b.byteslice(0, 100).to_s, uname: owner, gname: owner).to_s)
        copy(io, member.source, member.size) if member.type == :file
      end

      # The pax header of +member+, when its own header can't say its name
      # or its link's target.
      private def extend_header(io, member, name, split)
        link = member.link.b
        records = +"".b
        records << record("path", name) unless split && name.ascii_only?
        records << record("linkpath", link) unless link.bytesize <= 100 && link.ascii_only?
        return if records.empty?

        short = "PaxHeader/#{File.basename(member.name).b}".b.byteslice(0, 100).to_s
        io.write(Gem::Package::TarHeader.new(name: short, prefix: "".b, mode: 0o644, size: records.bytesize, mtime: member.time, typeflag: "x",
          uname: owner, gname: owner).to_s)
        io.write(records, "\0" * (-records.bytesize % 512))
      end

      # "LENGTH KEYWORD=VALUE\n", where LENGTH counts the whole record,
      # its own digits too.
      private def record(keyword, value)
        rest = " #{keyword}=".b + value + "\n".b
        length = rest.bytesize + rest.bytesize.to_s.bytesize
        length = rest.bytesize + length.to_s.bytesize
        length.to_s.b + rest
      end

      private def copy(io, source, size)
        copied = File.open(source, "rb") { |file| IO.copy_stream(file, io, size) }
        raise Error, "#{source} changed while the archive was written" unless copied == size

        io.write("\0" * (-size % 512))
      end
    end
  end
end
