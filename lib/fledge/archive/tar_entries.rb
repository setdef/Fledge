# frozen_string_literal: true

require "rubygems"
require "rubygems/package"
require_relative "../error"

module Fledge
  module Archive
    # The entries of a tar, each with the name and the link target it has.
    #
    # RubyGems' tar reader yields each block of a tar as it is. This reads
    # the blocks that say what a ustar header has no room for: GNU tar's
    # +L+ and +K+, a long name and a long link target, and POSIX's +x+ and
    # +g+, which hold +path+ and +linkpath+ records for the next entry and
    # for every later one.
    class TarEntries # :nodoc:
      # A pax record: its length, a keyword, and a value.
      RECORD = /\A\d+ ([^=]+)=(.*)\n\z/mn

      # A reader of the tar that +tar+ (an IO) gives, which a message calls
      # +path+.
      def initialize(tar, path)
        @tar = tar
        @path = path
        @global = {} # : Hash[String, String]
        @own = {} # : Hash[String, String]
      end

      # Yields each entry's name, without the <tt>./</tt> it may start with
      # and the slash a folder's ends with, its link's target, and its
      # block, whose +header+ says what it is and whose +read+ gives its
      # bytes. The folder the tar was packed in is no entry.
      def each
        Gem::Package::TarReader.new(@tar).each do |block|
          next if note(block)

          named = @global.merge(@own)
          @own = {}
          name = utf8(named.fetch("path") { block.header.full_name }).delete_prefix("./").delete_suffix("/")
          yield name, utf8(named.fetch("linkpath") { block.header.linkname }), block unless name.empty? || name == "."
        end
      rescue Gem::Package::Error => e
        raise Error, "fledge can't read #{@path}: #{e.message}"
      end

      # Notes what +block+ says of the entries after it, and returns whether
      # it says so.
      private def note(block)
        case block.header.typeflag
        when "L" then @own["path"] = string(block)
        when "K" then @own["linkpath"] = string(block)
        when "x" then @own.merge!(records(block))
        when "g" then @global.merge!(records(block))
        else return false
        end
        true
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

      private def utf8(bytes)
        bytes.dup.force_encoding(Encoding::UTF_8)
      end
    end
  end
end
