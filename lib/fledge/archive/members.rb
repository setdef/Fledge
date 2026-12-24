# frozen_string_literal: true

require_relative "../entry"
require_relative "../error"

module Fledge
  module Archive
    # What an archive of a folder holds: the folder, and everything in it
    # and below, under the folder's name. A file's bytes are read from the
    # disk when the archive is written. Its mode, and where a link leads,
    # come from what the caller knows of the folder, since a disk may keep
    # neither, as NTFS keeps no executable bit.
    class Members # :nodoc:
      # One member: its +name+ in the archive, its +type+, its +mode+, a
      # link's target, the file on this computer that holds a file's
      # bytes, how many they are, and the time it was written.
      Member = Data.define(:name, :type, :mode, :link, :source, :size, :time)

      # The mode of a file and of a folder that the caller knows nothing
      # of, such as the signature a tool wrote.
      MODES = { file: 0o644, directory: 0o755 }.freeze

      # The members of +folder+. +known+ is a Hash of Fledge::Entry by path
      # relative to it, which says each one's mode, and each link, whether
      # or not the disk has it; with +nil+, the disk says both.
      def initialize(folder, known:)
        @folder = folder
        @known = known&.transform_keys { |path| utf8(path) }
        @top = utf8(File.basename(folder))
      end

      # The members in the order of their names, each folder before what it
      # holds.
      def to_a
        paths = [""]
        walk("", paths)
        paths |= links
        paths.sort_by { |path| path.tr("/", "\0") }.map { |path| member(path) }
      end

      private def walk(relative, paths)
        Dir.children(File.join(@folder, relative), encoding: Encoding::UTF_8).each do |child|
          path = relative.empty? ? child : "#{relative}/#{child}"
          paths << path
          walk(path, paths) if File.lstat(File.join(@folder, path)).directory? && known(path)&.type != :symlink
        end
      end

      # The links the caller knows of, which a disk may not have.
      private def links
        (@known || {}).select { |_, entry| entry.type == :symlink }.keys
      end

      private def member(path)
        source = File.join(@folder, path)
        stat = File.lstat(source) if File.symlink?(source) || File.exist?(source)
        type = known(path)&.type || type_of(source)
        link = link_of(path, type, source)
        Member.new(name: path.empty? ? @top : "#{@top}/#{path}", type:, mode: mode_of(path, type), link:, source:,
          size: (type == :file) ? File.size(source) : 0, time: stat ? stat.mtime.to_i : Time.now.to_i)
      end

      private def mode_of(path, type)
        return known(path)&.mode || MODES.fetch(type) if @known

        File.lstat(File.join(@folder, path)).mode & 0o7777
      end

      private def link_of(path, type, source)
        return "" unless type == :symlink

        entry = known(path)
        return entry.link if entry
        raise Error, "#{source} is a symbolic link that the build did not make, so its archive can't say where it leads" if @known

        utf8(File.readlink(source))
      end

      private def type_of(source)
        return :symlink if File.symlink?(source)

        File.directory?(source) ? :directory : :file
      end

      private def known(path)
        @known&.fetch(path, nil)
      end

      private def utf8(path)
        path.dup.force_encoding(Encoding::UTF_8)
      end
    end
  end
end
