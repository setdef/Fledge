# frozen_string_literal: true

require "rubygems"
require "rubygems/package"
require "zlib"
require_relative "../entry"
require_relative "../error"

module Fledge
  module Archive
    # The entries of a <tt>.tar.gz</tt> as its headers list them, each a
    # Fledge::Entry with no content: the name, the type, the mode, and a
    # link's target. A computer whose disk keeps no executable bit, or
    # makes no symbolic link, still learns them from an archive it unpacks
    # with tar.
    #
    # RubyGems' tar reader yields each block of a tar as it is. This reads
    # the entries that say what a ustar header has no room for: GNU tar's
    # +L+ and +K+, a long name and a long link target, and POSIX's +x+ and
    # +g+, which hold +path+ and +linkpath+ records for the next entry and
    # for every later one. Any other type that is not a file, a folder, or
    # a symbolic link raises Fledge::Error, as does a name or a link
    # target that Fledge::Entry refuses.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Archive::Headers.read("hello.tar.gz").map { |entry| [entry.path, entry.mode] }
    #   # => [["hello", 0o755], ["hello/hello", 0o755]]
    #--
    # SPDX-SnippetEnd
    #++
    class Headers
      # The entry types of a tar header that are entries of the app. A
      # file's flag of one NUL, as old tars write it, reads as "0" in
      # RubyGems.
      TYPES = { "0" => :file, "2" => :symlink, "5" => :directory }.freeze

      # A pax record: its length, a keyword, and a value.
      RECORD = /\A\d+ ([^=]+)=(.*)\n\z/mn

      # The entries of the archive at +path+, in its order.
      def self.read(path)
        new(path).entries
      end

      # A reader of the archive at +path+.
      def initialize(path)
        @path = path
        @global = {} # : Hash[String, String]
        @own = {} # : Hash[String, String]
      end

      # The archive's entries, in its order.
      def entries
        found = [] # : Array[Entry]
        Zlib::GzipReader.open(@path) do |gzip|
          Gem::Package::TarReader.new(gzip).each { |block| take(block, found) }
        end
        found
      rescue Zlib::Error, Gem::Package::Error => e
        raise Error, "fledge can't read #{@path}: #{e.message}"
      end

      # Notes what +block+ says of the entry after it, or adds the entry it
      # is to +found+.
      private def take(block, found)
        header = block.header
        case header.typeflag
        when "L" then @own["path"] = string(block)
        when "K" then @own["linkpath"] = string(block)
        when "x" then @own.merge!(records(block))
        when "g" then @global.merge!(records(block))
        else
          entry = entry_of(header, @global.merge(@own))
          @own = {}
          found << entry if entry
        end
      end

      private def string(block)
        block.read.to_s.unpack1("Z*").to_s
      end

      # The records of a pax header (POSIX.1-2001, "pax Extended
      # Header"): each a length in decimal digits, which counts the whole
      # record, a space, a keyword, "=", a value, and a newline.
      private def records(block)
        data = block.read.to_s.b
        found = {} # : Hash[String, String]
        until data.empty?
          length = data.to_i
          record = data.byteslice(0, length).to_s
          named = record.match(RECORD)
          raise Error, "#{@path} holds a damaged pax header" unless named && record.bytesize == length

          keyword = named[1].to_s
          value = named[2].to_s
          raise Error, "#{@path} says an entry's size in a pax header, which fledge does not read" if keyword == "size"

          found[keyword] = value
          data = data.byteslice(length, data.bytesize).to_s
        end
        found
      end

      # The entry +header+ and the records +named+ say, or +nil+ for the
      # folder the archive was packed in, <tt>./</tt>.
      private def entry_of(header, named)
        name = utf8(named.fetch("path") { header.full_name })
        path = name.delete_prefix("./").delete_suffix("/")
        return nil if path.empty? || path == "."

        type = TYPES[header.typeflag] or
          raise Error, "#{@path} holds #{name} as a tar entry of type #{header.typeflag.inspect}, which fledge does not read"
        Entry.new(path:, type:, mode: header.mode & 0o7777, link: (type == :symlink) ? target(named.fetch("linkpath") { header.linkname }) : "")
      end

      private def target(link)
        link = utf8(link)
        raise Error, "#{@path} holds a symbolic link to #{link.inspect}, which is not a safe path for a link in an app" unless Entry.safe_path?(link)

        link
      end

      private def utf8(bytes)
        bytes.dup.force_encoding(Encoding::UTF_8)
      end
    end
  end
end
