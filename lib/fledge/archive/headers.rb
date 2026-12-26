# frozen_string_literal: true

require "zlib"
require_relative "../entry"
require_relative "../error"
require_relative "tar_entries"

module Fledge
  module Archive
    # The entries of a <tt>.tar.gz</tt> as its headers list them, each a
    # Fledge::Entry with no content: the name, the type, the mode, and a
    # link's target. A computer whose disk keeps no executable bit, or
    # makes no symbolic link, still learns them from an archive it unpacks
    # with tar.
    #
    # A type that is not a file, a folder, or a symbolic link raises
    # Fledge::Error, as does a name or a link target that Fledge::Entry
    # refuses.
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

      # The entries of the archive at +path+, in its order.
      def self.read(path)
        new(path).entries
      end

      # A reader of the archive at +path+.
      def initialize(path)
        @path = path
      end

      # The archive's entries, in its order.
      def entries
        found = [] # : Array[Entry]
        Zlib::GzipReader.open(@path) do |gzip|
          TarEntries.new(gzip, @path).each { |name, link, block| found << entry(name, link, block.header) }
        end
        found
      rescue Zlib::Error => e
        raise Error, "fledge can't read #{@path}: #{e.message}"
      end

      private def entry(path, link, header)
        type = TYPES[header.typeflag] or
          raise Error, "#{@path} holds #{path} as a tar entry of type #{header.typeflag.inspect}, which fledge does not read"
        Entry.new(path:, type:, mode: header.mode & 0o7777, link: (type == :symlink) ? target(link) : "")
      end

      private def target(link)
        raise Error, "#{@path} holds a symbolic link to #{link.inspect}, which is not a safe path for a link in an app" unless Entry.safe_path?(link)

        link
      end
    end
  end
end
