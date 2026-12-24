# frozen_string_literal: true

require "fileutils"
require "open3"
require "tmpdir"
require_relative "../error"
require_relative "../long_path"
require_relative "locked_folder"

module Fledge
  class MobileExtensions
    # Gives folders names with no space in them, for a phone's build:
    # mkmf, a Makefile, and a shell each split a compiler's path, or a
    # folder's in its flags, at a space, and a shell splits
    # <tt>$CC</tt> there however it is quoted, as a +configure+ script
    # expands it. A folder whose path has no space is its own name. Any
    # other gets one in a private folder under a root without one, which
    # #close removes: a symbolic link, or on Windows a junction, which
    # needs no administrator rights. There a name has no <tt>~</tt>
    # either: an 8.3 name does, and <tt>tar</tt> can't unpack into one.
    #
    # The private folder is this user's alone from the moment it exists:
    # of mode 0700, or on Windows a LockedFolder.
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

      # Makes the junction +link+ to the folder +target+ with cmd.exe's
      # +mklink+, which Ruby has no call for. Both paths reach cmd.exe in
      # variables, which it expands once, inside quotes, so no character
      # of a folder's name is read as part of the command. Raises
      # SystemCallError with what +mklink+ printed. +run+ takes what
      # Open3.capture2e does.
      def self.junction(target, link, run: Open3.method(:capture2e))
        paths = { "FLEDGE_LINK" => link.tr("/", "\\"), "FLEDGE_TARGET" => target.tr("/", "\\") }
        output, status = run.call(paths, 'mklink /J "%FLEDGE_LINK%" "%FLEDGE_TARGET%"')
        raise Errno::EIO, output.scrub.strip unless status.success?
      end

      # Creates the names of a build on +host+, whose private folder is
      # made in the first of +roots+ with no space in its path: by
      # default the computer's temporary folder, then <tt>/tmp</tt>, or
      # on Windows <tt>%ProgramData%</tt>. +linker+ makes each link, given
      # a target and the link's path. +maker+ makes the private folder in
      # a root, and returns its path.
      def initialize(host:, roots: nil, linker: nil, maker: nil)
        @host = host
        @roots = roots || [Dir.tmpdir, host.windows? ? ENV.fetch("ProgramData", nil) : "/tmp"].compact
        @linker = linker || (host.windows? ? SpacelessNames.method(:junction) : File.method(:symlink))
        @maker = maker || (host.windows? ? LockedFolder.method(:make) : -> (root) { Dir.mktmpdir("fledge-", root) })
        @links = [] # : Array[String]
        @private = nil # : String?
        @count = 0
      end

      # A name with no space for +folder+ and what is in it: +folder+
      # itself, or a link to it. Raises Fledge::Error, naming +folder+ as
      # the one to move, when no such name can be had.
      def link(folder)
        own = spelled(folder)
        return own if usable?(own)

        name = next_name(folder)
        naming(folder) { @linker.call(File.expand_path(own), name) }
        @links << name
        name
      end

      # A folder to build in with no space in its real path, in place of
      # +folder+, which need not exist if its parent does: +folder+
      # itself, or a new, empty one. A link would not do, since a program
      # can read its working folder's real path. Raises Fledge::Error as
      # #link does.
      def fresh(folder)
        own = spelled(folder)
        return own if usable?(@host.windows? ? own : File.realdirpath(own))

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
      # in, but nothing the links lead to: each link is removed by itself
      # first, so that removing the folder never walks into one.
      def close
        @links.each { |link| unlink(link) }
        made = @private
        FileUtils.rm_rf(made) if made
      end

      # +folder+ as a name is judged and given: on Windows by its long
      # names (Fledge::LongPath).
      private def spelled(folder)
        @host.windows? ? LongPath.of(folder) : folder
      end

      private def usable?(path)
        !path.match?(@host.windows? ? /[\s~]/ : /\s/)
      end

      # A junction is removed as an empty folder is, and leaves what it
      # leads to.
      private def unlink(link)
        @host.windows? ? Dir.rmdir(link) : File.unlink(link)
      rescue Errno::ENOENT
        nil
      end

      private def next_name(folder)
        parent = @private ||= make_private(folder)
        File.join(parent, (@count += 1).to_s)
      end

      private def make_private(folder)
        root = @roots.select { |each| File.directory?(each) }.map { |each| @host.windows? ? LongPath.of(each) : File.realpath(each) }
          .find { |each| usable?(each) }
        raise Error, refusal(folder, "none of #{@roots.join(', ')} is a folder without one") unless root

        naming(folder) { @maker.call(root) }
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
