# frozen_string_literal: true

require_relative "../package"

require "rubygems"
require "rubygems/package"
require "zlib"
require_relative "../../error"

module Fledge
  class Packages
    class Npm < Package
      # A package's file for npm, a gzipped tar with everything under
      # +package+. It is the same bytes wherever it is written from the
      # same files, so it records no time or system of the computer.
      class Tarball
        # The time every entry records, the one npm pack records.
        TIME = 499_162_500

        # The tarball at +path+.
        def initialize(path)
          @path = path
        end

        # Writes +files+, each a PackedFile, in their order.
        def write(files)
          Zlib::GzipWriter.open(@path) do |gzip|
            gzip.mtime = TIME
            files.each { |file| add(gzip, file) }
            gzip.write("\0" * 1024)
          end
          # The gzip header's byte for the system that wrote it (RFC 1952),
          # as unknown.
          File.open(@path, "r+b") do |io|
            io.seek(9)
            io.write("\xFF".b)
          end
        end

        private def add(io, file)
          data = file.read
          name, prefix = split("package/#{file.path}")
          header = Gem::Package::TarHeader.new(name:, prefix:, mode: file.mode, size: data.bytesize, mtime: TIME)
          io.write(header.to_s, data, "\0" * (-data.bytesize % 512))
        end

        # A tar header holds a name of 100 bytes, and 155 of the folders
        # before it.
        private def split(path)
          bytes = path.b
          return [bytes, "".b] if bytes.bytesize <= 100

          at = bytes.index("/", bytes.bytesize - 101)
          return [bytes.byteslice(at + 1, bytes.bytesize).to_s, bytes.byteslice(0, at).to_s] if at && at <= 155 && at < bytes.bytesize - 1

          raise Error, "#{path} is too long a path for a package for npm, which holds 100 bytes of a file's name and 155 of its folders"
        end
      end
    end
  end
end
