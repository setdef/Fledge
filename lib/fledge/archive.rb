# frozen_string_literal: true

require "fileutils"
require_relative "archive/headers"
require_relative "archive/members"
require_relative "archive/tar_gz_writer"
require_relative "archive/zip_writer"
require_relative "command"

module Fledge
  # Packs a folder into the archive it ships in, and unpacks one.
  #
  # A runtime arrives as a <tt>.tar.gz</tt>, and a built app leaves as
  # one, or as a <tt>.zip</tt> on Windows, where a person opens one with
  # a double-click. Fledge writes both itself, the same way on every
  # system, with a neutral owner, id 0 with no name, as an archive meant
  # to be passed on has, not the account that built it. A file's bytes
  # come from the disk, and its mode and where a link leads from what the
  # caller knows, when it says (Archive.pack), so that the archive is
  # right whatever the disk can keep.
  #
  # It unpacks an archive into a folder, lists its paths, and reads one
  # file from it, which is how Fledge reads what a runtime holds before
  # it unpacks it, with the computer's own tar: GNU tar or BusyBox's on
  # Linux, bsdtar (libarchive) on macOS, and on Windows 11 the bsdtar
  # Windows ships as <tt>System32\\tar.exe</tt>. On Windows it names that
  # one, since another tar on the +PATH+, such as Git's GNU tar, reads
  # <tt>C:</tt> as a host name. That tar reads its arguments in the
  # system's ANSI code page, which turns a folder named
  # <tt>Prüfung 日本</tt> into <tt>Pr?fung ??</tt>, so no path of a folder
  # goes to it as an argument there: it unpacks in the folder it unpacks
  # into, with the archive on its standard input, which Ruby opens by its
  # UTF-16 name.
  #
  # Use it to unpack a runtime and to pack a built app.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   Fledge::Archive.pack("dist/MyApp-x86_64-linux", to: "dist/MyApp-x86_64-linux.tar.gz")
  #   Fledge::Archive.unpack("dist/MyApp-x86_64-linux.tar.gz", into: "/tmp/unpacked")
  #   Fledge::Archive.names("dist/MyApp-x86_64-linux.tar.gz").first # => "MyApp-x86_64-linux/"
  #--
  # SPDX-SnippetEnd
  #++
  module Archive
    # The extension of a gzipped tar archive.
    TAR_GZ = ".tar.gz"

    # The extension of a ZIP archive.
    ZIP = ".zip"

    # What to do when this computer has no tar.
    INSTALL = "Every macOS, Linux, and Windows 11 or newer has one; install tar."

    # Packs +folder+ into the archive +to+, whose extension, TAR_GZ or
    # ZIP, says which, under +folder+'s own name, and returns +to+.
    #
    # +known+ says each file's and folder's mode, and each symbolic link,
    # whether or not the disk has it, as a Hash of Fledge::Entry by path
    # relative to +folder+; a path it does not hold is a file or a folder
    # of the usual mode. With +nil+, the disk says both.
    #
    # Raises Fledge::Error for a symbolic link a ZIP would hold, or one on
    # the disk that +known+ does not.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   known = { "hello" => Fledge::Entry.file("hello", "", mode: 0o755) }
    #   Fledge::Archive.pack("dist/Hello-x86_64-linux", to: "dist/Hello-x86_64-linux.tar.gz", known:)
    #--
    # SPDX-SnippetEnd
    #++
    def self.pack(folder, to:, known: nil)
      FileUtils.rm_f(to)
      writer = to.end_with?(ZIP) ? ZipWriter : TarGzWriter
      writer.new(to).write(Members.new(folder, known:).to_a)
      to
    end

    # Unpacks the archive +archive+ into the folder +into+, which it
    # creates: all of it, or with +only+, those paths in it and what they
    # hold. Raises Fledge::Error when tar fails.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Archive.unpack("fledge-runtime-0.0.1-x86_64-linux.tar.gz", into: "/tmp/runtime")
    #--
    # SPDX-SnippetEnd
    #++
    def self.unpack(archive, into:, only: [], except: [])
      FileUtils.mkdir_p(into)
      skip = except.map { |name| "--exclude=#{name}" }
      if Gem.win_platform?
        Command.run(tar, "-xf", "-", *skip, *only, chdir: into, input: archive, install: INSTALL)
      else
        Command.run(tar, "-xf", archive, "-C", into, *skip, *only, install: INSTALL)
      end
      into
    end

    # Unpacks the <tt>.tar.gz</tt> +archive+ into the folder +into+ as .unpack
    # does, with a copy of the file it leads to in the place of each symbolic
    # link, for a compiler on Windows, where an account may not make links. A
    # link that leads to no file is left out.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Archive.unpack_without_links("fledge-runtime-0.0.1-x86_64-linux.tar.gz", into: "C:/tmp/runtime")
    #--
    # SPDX-SnippetEnd
    #++
    def self.unpack_without_links(archive, into:)
      links = Headers.read(archive).select { |entry| entry.type == :symlink }.to_h { |entry| [entry.path, File.join(File.dirname(entry.path), entry.link)] }
      unpack(archive, into:, except: links.keys)
      links.each_key do |path|
        target = path
        links.size.times { target = links.fetch(target, target) }
        found = File.join(into, target)
        FileUtils.cp(found, File.join(into, path)) if File.file?(found)
      end
      into
    end

    # The path of every entry in +archive+, as tar lists them, a folder's
    # with a slash at its end, one per line as tar prints them (with
    # Windows' line endings on Windows).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Archive.names("hello.tar.gz") # => ["hello/", "hello/hello"]
    #--
    # SPDX-SnippetEnd
    #++
    def self.names(archive)
      listing = Gem.win_platform? ? Command.read(tar, "-tf", "-", input: archive, install: INSTALL) : Command.read(tar, "-tf", archive, install: INSTALL)
      listing.force_encoding(Encoding::UTF_8).lines(chomp: true)
    end

    # The contents of the file +name+ in +archive+, as bytes.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Archive.read("hello.tar.gz", "hello/main.rb") # => "puts 'hi'\n"
    #--
    # SPDX-SnippetEnd
    #++
    def self.read(archive, name)
      return Command.read(tar, "-xOf", "-", name, input: archive, install: INSTALL) if Gem.win_platform?

      Command.read(tar, "-xOf", archive, name, install: INSTALL)
    end

    # The tar in +archive+, a <tt>.tar.xz</tt>, as bytes, for a reader that
    # chooses what of it to write, as Archive::TarEntries does. The program
    # +xz+ unpacks it, which GNU tar runs too. A computer without one has a
    # bsdtar, which writes the entries of an archive again as a tar.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Archive.unxz("data.tar.xz").byteslice(257, 5) # => "ustar"
    #--
    # SPDX-SnippetEnd
    #++
    def self.unxz(archive, xz: "xz")
      Command.read(xz, "-dc", input: archive, install: "Install xz, such as with apt-get install xz-utils.")
    rescue Command::Missing
      raise unless Command.read(tar, "--version", install: INSTALL).include?("bsdtar")

      Command.read(tar, "-cf", "-", "--format=gnutar", "@-", input: archive, install: INSTALL)
    end

    # The tar to run: Windows' own, or the first on the +PATH+.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::Archive.tar # => "tar", or "C:\\Windows\\System32\\tar.exe"
    #--
    # SPDX-SnippetEnd
    #++
    def self.tar
      return "tar" unless Gem.win_platform?

      File.join(ENV.fetch("SystemRoot", "C:\\Windows"), "System32", "tar.exe")
    end
  end
end
