# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require_relative "../error"

module Fledge
  class MobileExtensions
    # Gives folders names with no space in them, for a phone's build:
    # mkmf, a Makefile, and a shell each split a compiler's path, or a
    # folder's in its flags, at a space, and a shell splits
    # <tt>$CC</tt> there however it is quoted, as a +configure+ script
    # expands it. A folder whose path has no space is its own name. Any
    # other gets one in a private folder under a root without one, the
    # computer's temporary folder or else <tt>/tmp</tt>, which #close
    # removes. A Windows computer's folders keep their names.
    #
    # Use it from Fledge::MobileExtensions and what builds with it, for
    # one build, with SpacelessNames.open.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::MobileExtensions::SpacelessNames.open(host:) do |names|
    #     names.link("/Users/jo/Android Sdk/ndk") # => "/tmp/fledge-20261224-1-abc/1"
    #   end
    #--
    # SPDX-SnippetEnd
    #++
    class SpacelessNames
      # Yields the names of a build on the computer +host+, a
      # Fledge::Platform, and removes what they made however the block
      # ends. It takes the options of SpacelessNames.new.
      def self.open(host:, **)
        names = new(host:, **)
        begin
          yield names
        ensure
          names.close
        end
      end

      # Creates the names of a build on +host+, whose private folder is
      # made in the first of +roots+ with no space in its real path, and
      # whose links +linker+ makes, given a target and the link's path.
      def initialize(host:, roots: [Dir.tmpdir, "/tmp"], linker: File.method(:symlink))
        @host = host
        @roots = roots
        @linker = linker
        @private = nil # : String?
        @count = 0
      end

      # A name with no space for +folder+ and what is in it: +folder+
      # itself, or a link to it. Raises Fledge::Error, naming +folder+ as
      # the one to move, when no such name can be had.
      def link(folder)
        return folder if keeps?(folder)

        name = next_name(folder)
        naming(folder) { @linker.call(File.expand_path(folder), name) }
        name
      end

      # A folder to build in with no space in its real path, in place of
      # +folder+, which need not exist if its parent does: +folder+ itself, or a new, empty
      # one. A link would not do, since a program reads its working
      # folder's real path. Raises Fledge::Error as #link does.
      def fresh(folder)
        return folder if keeps?(File.realdirpath(folder))

        name = next_name(folder)
        naming(folder) { Dir.mkdir(name) }
        name
      end

      # The variables that give a build's programs a temporary folder with
      # no space in its path, in place of +usual+: none when +usual+ is
      # one. A program that writes its temporary folder's path unquoted
      # would otherwise split it.
      def temporary_environment(usual = Dir.tmpdir)
        folder = fresh(usual)
        return {} if folder == usual

        %w[TMPDIR TEMP TMP].to_h { |name| [name, folder] }
      end

      # Removes the private folder, with its links and the folders built
      # in, but not what the links lead to.
      def close
        made = @private
        FileUtils.rm_rf(made) if made
      end

      private def keeps?(folder)
        @host.windows? || !folder.match?(/\s/)
      end

      private def next_name(folder)
        parent = @private ||= make_private(folder)
        File.join(parent, (@count += 1).to_s)
      end

      private def make_private(folder)
        root = @roots.select { |each| File.directory?(each) }.map { |each| File.realpath(each) }.grep_v(/\s/).first
        raise Error, refusal(folder, "none of #{@roots.join(', ')} is a folder without one") unless root

        naming(folder) { Dir.mktmpdir("fledge-", root) }
      end

      private def naming(folder)
        yield
      rescue SystemCallError => e
        raise Error, refusal(folder, e.message)
      end

      private def refusal(folder, reason)
        "fledge can't compile gems' extensions in or with #{folder}, since a compiler takes no path with a space and " \
          "fledge could make no name without one for it: #{reason}. Move #{folder} to a folder with no space in its path."
      end
    end
  end
end
