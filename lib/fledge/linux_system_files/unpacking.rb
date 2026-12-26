# frozen_string_literal: true

require "fileutils"
require_relative "../archive/tar_entries"
require_relative "../entry"
require_relative "../error"

module Fledge
  class LinuxSystemFiles
    # Writes what a compiler and a linker read of a system's archives into a
    # +folder+, the same files on every computer. +source+, a Debian or a
    # Musl, says which files, and where each goes.
    #
    # A link becomes a copy of the file it leads to in the +folder+, since a
    # Windows account may not make links, and since some lead from the top of
    # the system. A link to a file that isn't there, such as to a library of a
    # package that Fledge doesn't take, is left out. So are two files whose
    # names differ only by case (headers of the kernel's packet filter): most
    # disks of macOS and Windows keep one of them, and a gem would be compiled
    # with the other's text, where the compiler now says that there is none.
    class Unpacking # :nodoc:
      def initialize(folder, source)
        @folder = folder
        @source = source
        @links = {} # : Hash[String, String]
        @written = {} # : Hash[String, String]
      end

      # Writes the files of the tar that +tar+ (an IO) gives, which a message
      # calls +name+, and notes its links.
      def add(tar, name)
        Archive::TarEntries.new(tar, name).each do |given, link, block|
          path = @source.place(given) or next
          raise Error, "#{name} holds #{given}, which is not a safe path" unless Entry.safe_path?(path)

          case block.header.typeflag
          when "0" then file(path, block)
          when "2" then link(path, link)
          end
        end
      end

      # Copies what each link leads to into its place.
      def finish
        @links.each_key do |path|
          found = follow(path)
          copy(found, path) if found
        end
      end

      private def link(path, target)
        @links[path] = target.start_with?("/") ? target.delete_prefix("/") : File.join(File.dirname(path), target)
      end

      private def file(path, block)
        target = @source.link(path)
        return link(path, target) if target

        same = @written[path.downcase]
        return FileUtils.rm_f(File.join(@folder, same)) if same && same != path

        @written[path.downcase] = path
        to = File.join(@folder, path)
        FileUtils.mkdir_p(File.dirname(to))
        File.binwrite(to, block.read.to_s)
      end

      # The path of the file that the link at +path+ leads to, or +nil+.
      private def follow(path)
        seen = [] # : Array[String]
        while (link = @links[path])
          return if seen.include?(path)

          seen << path
          path = File.expand_path(link, "/").sub(%r{\A(?:[A-Za-z]:)?/}, "")
        end
        path if File.file?(File.join(@folder, path))
      end

      private def copy(from, to)
        to = File.join(@folder, to)
        FileUtils.mkdir_p(File.dirname(to))
        FileUtils.cp(File.join(@folder, from), to)
      end
    end
  end
end
