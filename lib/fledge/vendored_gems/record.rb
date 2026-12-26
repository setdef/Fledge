# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "rubygems/package"
require "stringio"
require "zlib"
require_relative "../entry"
require_relative "../error"
require_relative "../repeatable_tar_gz"
require_relative "layout"
require_relative "origin"

module Fledge
  class VendoredGems
    # One compiled gem, as a file of <tt>vendor/fledge</tt> holds it: its
    # Origin; the +libraries+ of a phone's build, by slice and kind, each its
    # name and the paths an app has it at; and the files the build left, as
    # lists of Fledge::Entry by what they are.
    #
    # The file is a gzipped tar of MANIFEST and of each file's bytes, named
    # by their SHA-256, so that bytes the build left at two paths are held
    # once. Every path is in MANIFEST alone: the tar unpacks to nothing that
    # could leave a folder. Entry judges each path as it is read, and Layout
    # what they are together.
    class Record < Data.define(:origin, :libraries, :entries) # :nodoc:
      # The number of the file's format. Raise it with any change to what a
      # file holds or to what a build leaves for the app, so that no Fledge
      # misreads another's.
      FORMAT = 1

      MANIFEST = "fledge-compiled-gem.json"

      # How many bytes a file may unpack to: UNPACKED, or RATIO for each of its
      # own where that is more. Compiled code packs to a third or so, and a
      # file made to fill a computer's memory to a thousandth.
      UNPACKED = 128 * 1024 * 1024
      RATIO = 100

      # A file in the tar.
      Member = Data.define(:path, :mode, :read)

      # Why a file can't be used, as the end of a sentence about it.
      class Unusable < Error; end

      # The Record in the file at +path+. Raises Unusable for a damaged file,
      # for one that holds what no Fledge writes, and for one in a format this
      # Fledge doesn't read.
      def self.read(path)
        members = {} # : Hash[String, String]
        Gem::Package::TarReader.new(StringIO.new(unpacked(File.binread(path)))).each { |entry| members[entry.full_name] = entry.read.to_s }
        said = JSON.parse(members.fetch(MANIFEST))
        format = said.fetch("format")
        raise Unusable, "was written by another version of Fledge, in a form that Fledge #{VERSION} doesn't read" unless format == FORMAT

        entries = said.fetch("entries").transform_values { |held| held.map { |each| entry(each, members) } }
        origin = Origin.from(said.fetch("origin"))
        libraries = said.fetch("libraries")
        Layout.check(origin.platform, libraries, entries)
        new(origin:, libraries:, entries:)
      rescue Unusable
        raise
      rescue Zlib::Error, Gem::Package::Error, JSON::ParserError, KeyError, TypeError, ArgumentError, NoMethodError, Error
        raise Unusable, "is damaged"
      end

      # The bytes that +packed+ unpacks to. Raises Unusable once there are
      # more than a file may have, and Zlib::Error for a file that is cut
      # short or goes on after its end. +inflate+ is zlib's reader of gzip,
      # which compares the content with the checksum that ends the file. A
      # Zlib::GzipReader asked for a number of bytes does so only once it is
      # read past the last of them, or closed.
      def self.unpacked(packed, inflate: Zlib::Inflate.new(Zlib::MAX_WBITS + 16))
        limit = [UNPACKED, packed.bytesize * RATIO].max
        bytes = "".b
        inflate.inflate(packed) do |piece|
          bytes << piece
          raise Unusable, "unpacks to far more than a compiled gem holds" if bytes.bytesize > limit
        end
        raise Zlib::DataError, "not one whole gzip file" unless inflate.finished? && inflate.total_in == packed.bytesize

        bytes
      end

      # The Fledge::Entry that +said+ describes, with its bytes from
      # +members+. Raises KeyError when they are not the ones it names.
      private_class_method def self.entry(said, members) # :nodoc:
        sha256 = said["sha256"]
        content = sha256 ? members.fetch(sha256) : ""
        raise KeyError, "other bytes" if sha256 && Digest::SHA256.hexdigest(content) != sha256

        type = Entry::TYPES.find { |each| each.to_s == said["type"] } or raise KeyError, "no type"
        Entry.new(path: said.fetch("path"), type:, mode: said.fetch("mode"), content:, link: said["link"].to_s)
      end

      # The entries of the kind +name+: none when the file has none.
      def files(name)
        entries.fetch(name, [])
      end

      # Writes the file at +path+, whole or not at all.
      def write(path)
        contents = entries.values.flatten.select { |entry| entry.type == :file }.to_h { |entry| [Digest::SHA256.hexdigest(entry.content.to_s), entry.content.to_s] }
        members = [Member.new(MANIFEST, 0o644, manifest), *contents.sort.map { |sha256, content| Member.new(sha256, 0o644, content) }]
        part = "#{path}.#{Process.pid}.part"
        FileUtils.rm_f(part)
        RepeatableTarGz.new(part, kind: "a compiled gem").write(members)
        File.rename(part, path)
      ensure
        FileUtils.rm_f(part) if part
      end

      private def manifest
        JSON.pretty_generate("format" => FORMAT, "origin" => origin.to_h, "libraries" => libraries,
          "entries" => entries.transform_values { |held| held.map { |entry| said(entry) } })
      end

      private def said(entry)
        held = { "path" => entry.path, "type" => entry.type, "mode" => entry.mode }
        case entry.type
        when :file then held.merge("sha256" => Digest::SHA256.hexdigest(entry.content.to_s))
        when :symlink then held.merge("link" => entry.link)
        else held
        end
      end
    end
  end
end
