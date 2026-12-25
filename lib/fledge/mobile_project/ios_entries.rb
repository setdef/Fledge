# frozen_string_literal: true

require "fileutils"
require_relative "../error"

module Fledge
  class MobileProject
    # What goes into the Ruby root of an iOS app's project, which a
    # developer may copy to a Mac from a computer that makes it, by any
    # means: as a zip, or over a file system that keeps no symbolic link.
    #
    # So the project holds no symbolic link of the app's or a gem's: each
    # is listed in LINKS, which the build phase (IOS::SCRIPT) makes again
    # in the app. And the project holds no two paths that differ only in
    # case, or in the form of their Unicode, which a Mac's usual disk
    # keeps one file for, so Xcode would build an app with one of them.
    #
    # Use it from MobileProject::IOS, for every entry the project adds,
    # and #write_links once all are in.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   entries = Fledge::MobileProject::IOSEntries.new
    #   entries.write(Fledge::Entry.symlink("app/current", "v2"), "dist/Hello-ios/fledge")
    #   entries.write_links("dist/Hello-ios") # writes "app/current\tv2\n" to dist/Hello-ios/fledge.symlinks
    #--
    # SPDX-SnippetEnd
    #++
    class IOSEntries
      # The list in the project of the app's symbolic links: a line each,
      # the link's path under the app's fledge/ folder, a tab, and what it
      # leads to.
      LINKS = "fledge.symlinks"

      # Starts with no link listed and no path written.
      def initialize
        # @type var links: Hash[String, String]
        links = {}
        @links = links
        # @type var names: Hash[String, String]
        names = {}
        @names = names
      end

      # Writes +entry+ into +root+, or lists it when it is a link. Raises
      # Fledge::Error for a path that a Mac's disk could not tell from
      # another's, for a path through a listed link, and for a link whose
      # path or target the list can't hold.
      def write(entry, root)
        refuse_twin(entry.path)
        refuse_link_above(entry.path)
        (entry.type == :symlink) ? list(entry) : entry.write_into(root)
      end

      # Whether a link is listed at +path+.
      def link?(path)
        @links.key?(path)
      end

      # The folder or file of +path+, or above it, that is a listed link, or
      # +nil+ for none.
      def linked_above(path)
        names = path.split("/")
        (1...(names.size)).map { |count| names.first(count).join("/") }.find { |above| link?(above) }
      end

      # Takes the link at +path+ off the list, for a file that takes its
      # place.
      def forget(path)
        @links.delete(path)
      end

      # Writes LINKS into the folder +project+, empty for an app with none,
      # so that the build phase can tell it from a list that is missing.
      def write_links(project)
        File.binwrite(File.join(project, LINKS), @links.map { |path, target| "#{path}\t#{target}\n" }.join)
      end

      # Keeps what +entry+, a link, leads to, with <tt>/</tt> between names,
      # as Windows may give it otherwise.
      private def list(entry)
        target = entry.link.tr("\\", "/")
        if "#{entry.path}#{target}".match?(/[\t\r\n]/)
          raise Error, "#{entry.path.inspect} is a link, and its path or what it leads to holds a tab or a line break, " \
            "which an iOS app's project can't list"
        end

        @links[entry.path] = target
      end

      private def refuse_link_above(path)
        above = linked_above(path)
        raise Error, "#{path.inspect} would be written through the symlink #{above}" if above
      end

      # Raises Fledge::Error when +path+, or a folder above it, differs from
      # one already written only in case or Unicode form.
      private def refuse_twin(path)
        names = path.split("/")
        (1..(names.size)).each do |count|
          written = names.first(count).join("/")
          other = (@names[folded(written)] ||= written)
          next if other == written

          raise Error, "#{other} and #{written} differ only in case or in the form of their Unicode, and a Mac's usual disk " \
            "keeps one file for both, so an iOS app built there would hold one of them. Rename one."
        end
      end

      private def folded(path)
        text = path.dup.force_encoding(Encoding::UTF_8)
        text.valid_encoding? ? text.unicode_normalize(:nfc).downcase(:fold) : path.b.downcase
      end
    end
  end
end
