# frozen_string_literal: true

require "tmpdir"
require_relative "../archive/members"

module Fledge
  module LinuxPackage
    # The files, folders, and links that a package installs, or that one of
    # a .deb's tars holds, each at its
    # path under <tt>/</tt>, with the folders above it, and all of them with
    # one time, so that the same app makes the same bytes on every computer.
    class Tree # :nodoc:
      # A tree whose generated files are written into a folder of its own in
      # +work+, and whose members all have +time+.
      def initialize(work, time:)
        @time = time
        @generated = Dir.mktmpdir("tree", work)
        @members = {} # : Hash[String, Archive::Members::Member]
      end

      # Puts +member+, one of an app folder's (Archive::Members), at +path+.
      def put(path, member)
        above(path)
        @members[path] = member.with(name: name(path), time: @time)
      end

      # Puts a file that holds +content+ at +path+, with +mode+.
      def file(path, content, mode: 0o644)
        source = File.join(@generated, @members.size.to_s)
        File.binwrite(source, content)
        put(path, Archive::Members::Member.new(name: path, type: :file, mode:, link: "", source:, size: content.bytesize, time: 0))
      end

      # Puts a symbolic link to +target+ at +path+.
      def link(path, target)
        put(path, Archive::Members::Member.new(name: path, type: :symlink, mode: 0o777, link: target, source: "", size: 0, time: 0))
      end

      # Puts the app's folder +folder+, each file where +layout+ places it,
      # and then what a person reaches the app by. +known+ is what the build
      # knows of each file's mode and each link (Archive::Members).
      def app(folder, known, layout)
        top = File.basename(folder).dup.force_encoding(Encoding::UTF_8)
        Archive::Members.new(folder, known:).to_a.each do |member|
          path = layout.place((member.name == top) ? "" : member.name.delete_prefix("#{top}/"))
          put(path, member) if path
        end
        layout.add(self)
      end

      # The members, each folder before what it holds, in the order of
      # their paths.
      def members
        @members.keys.sort_by { |path| path.tr("/", "\0") }.map { |path| @members.fetch(path) }
      end

      # The size of the files in KiB, rounded up, as Debian Policy 5.6.20
      # asks of Installed-Size.
      def kibibytes
        bytes = @members.values.sum { |member| (member.type == :file) ? member.size : 0 }
        (bytes / 1024.0).ceil
      end

      # Puts each folder above +path+ that isn't there yet.
      private def above(path)
        parent = File.dirname(path)
        parent = "" if parent == "."
        return if path.empty? || @members.key?(parent)

        above(parent)
        @members[parent] = Archive::Members::Member.new(name: name(parent), type: :directory, mode: 0o755, link: "", source: "", size: 0,
          time: @time)
      end

      private def name(path)
        path.empty? ? "." : "./#{path}"
      end
    end
  end
end
