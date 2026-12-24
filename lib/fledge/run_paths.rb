# frozen_string_literal: true

require "digest"
require "tmpdir"
require_relative "binary"
require_relative "entry"
require_relative "error"
require_relative "install_name_tool"
require_relative "universal_file"

module Fledge
  # The run paths of the compiled files an app's gems and shipped
  # libraries come with (RUNPATH and RPATH of an ELF file, LC_RPATH of a
  # Mach-O file), with every folder that isn't relative to the file taken
  # out.
  #
  # A compiled file's run paths tell the loader where to search for the
  # libraries it needs, before the system's folders. A path to a folder
  # of the computer that built the file, such as the runtime's library
  # folder that mkmf links every extension with
  # (<tt>-Wl,-rpath,$(libdir)</tt>, from RbConfig's RPATHFLAG), or the
  # builder's Ruby under <tt>/usr/local/rake-compiler</tt> in a
  # precompiled gem, would go to every computer the app goes to. Each
  # file keeps its run paths that are relative to the file
  # (<tt>$ORIGIN</tt> and <tt>${ORIGIN}</tt> in ELF,
  # <tt>@loader_path</tt> in Mach-O), in order, and every other goes:
  # absolute ones, ones relative to the working directory, and
  # <tt>@executable_path</tt>, which leads from whichever program loads
  # the file, not from the file.
  #
  # An ELF file is edited with the patchelf gem, and a Mach-O file with
  # Xcode's <tt>install_name_tool</tt>, then signed ad hoc, as Apple
  # Silicon runs only signed code (Fledge::InstallNameTool). A file with
  # nothing to take out is left as it came.
  #
  # Use one for all the files of one build, so that a file's bytes are
  # edited once whichever of its places asks.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   run_paths = Fledge::RunPaths.new(readers: Fledge::Binary::Readers.local("linux"), os: "linux")
  #   run_paths.clean({ "lib/xml.so" => File.binread("xml.so") }) # RUNPATH "/usr/local/lib:$ORIGIN/../ports" becomes "$ORIGIN/../ports"
  #--
  # SPDX-SnippetEnd
  #++
  class RunPaths
    # The one folder a file keeps when every folder it listed was
    # absolute: its own, which the loader reads from the file's place.
    # PatchELF cannot remove the tag, and no loader reads this as
    # anything else.
    OWN_FOLDER = "$ORIGIN"

    # A run path the loader reads from the file's own place:
    # <tt>$ORIGIN</tt> or <tt>${ORIGIN}</tt>, alone or followed by a
    # path.
    RELATIVE = %r{\A\$(?:ORIGIN|\{ORIGIN\})(?:/|\z)}

    # A Mach-O run path relative to the file: <tt>@loader_path</tt>,
    # alone or followed by a path.
    LOADER_RELATIVE = %r{\A@loader_path(?:/|\z)}

    # Creates the cleaner for an app for +os+ (Fledge::Platform#os).
    # +readers+ are the tools that read a Mach-O file's run paths
    # (Fledge::Binary::Readers).
    def initialize(readers:, os:)
      @readers = readers
      @format = Binary::LOADED_BY.fetch(os)
      @done = {} # : Hash[String, [String, Array[String]]]
      @rpaths = {} # : Hash[String, Array[String]]
    end

    # +entries+, with each compiled file's run paths holding only the
    # folders relative to the file, in the order it listed them. A file
    # with nothing to take out is returned as it is. Raises
    # Fledge::Error naming a file that cannot be read or edited.
    def relative(entries)
      files = entries.select { |entry| entry.type == :file }.to_h { |entry| [entry.path, entry.content.to_s] }
      cleaned = clean(files)
      entries.map do |entry|
        (entry.type == :file && !cleaned.fetch(entry.path).equal?(files.fetch(entry.path))) ? entry.with(content: cleaned.fetch(entry.path)) : entry
      end
    end

    # +files+ (bytes by path), each compiled file cleaned as #relative
    # does.
    def clean(files)
      read_rpaths(files)
      files.to_h { |path, content| [path, settle(path, content).first] }
    end

    # The run paths taken out of the file whose bytes, as they came, are
    # +content+, in the order it listed them: none for a file #clean has
    # not seen, or one with nothing to take out.
    def removed(content)
      return [] unless loaded?(content)

      @done[Digest::SHA256.digest(content)]&.last || []
    end

    # Whether +content+ (or its first eight bytes, which will do) is in
    # the format the app's system loads. A file in another system's
    # format never loads there, so it ships as it came and no tool need
    # read it.
    def loaded?(content)
      Binary.format_of(content.byteslice(0, 8).to_s) == @format
    end

    private def settle(path, content)
      case loaded?(content) && @format
      when :elf then elf(path, content)
      when :macho then @done[Digest::SHA256.digest(content)] ||= universal?(content) ? universal(path, content) : macho(path, content)
      else [content, []]
      end
    end

    # Reads the run paths of every Mach-O file of +files+ not yet seen,
    # in one run of the tool, when the app's system loads Mach-O files.
    private def read_rpaths(files)
      return unless @format == :macho

      fresh = files.select { |_, content| loaded?(content) && !universal?(content) }
        .to_h { |path, content| [Digest::SHA256.digest(content), [path, content]] }
        .reject { |digest, _| @rpaths.key?(digest) }
      return if fresh.empty?

      parsed = Binary.parse(fresh.values.to_h, readers: @readers)
      fresh.each do |digest, (path, _)|
        binary = parsed[path] or raise Error, "#{path} is a Mach-O file that Fledge could not read to take other computers' folders out of its run paths."
        @rpaths[digest] = binary.rpaths
      end
    end

    # +content+, a Mach-O file, with each run path that is not
    # relative to the file deleted, and the paths it deleted.
    private def macho(path, content)
      gone = @rpaths.fetch(Digest::SHA256.digest(content)).grep_v(LOADER_RELATIVE)
      return [content, []] if gone.empty?

      [InstallNameTool.edit(content, *gone.flat_map { |rpath| ["-delete_rpath", rpath] }, name: File.basename(path)), gone]
    rescue Error => e
      raise Error, "#{path} is a Mach-O file that Fledge could not edit to take other computers' folders out of its run paths: #{e.message}"
    end

    # +content+, a universal Mach-O file, with each part's run paths that
    # are not relative to the file deleted, and the paths it deleted. Each
    # part is read and edited as the thin file it is, since the parts
    # may list different run paths and install_name_tool fails when a
    # part lacks one it is told to delete.
    private def universal(path, content)
      name = File.basename(path)
      parts = UniversalFile.split(content, name:)
      read = Binary.parse(parts, readers: @readers)
      gone = parts.to_h do |arch, _|
        binary = read[arch] or raise Error, "#{path} is a Mach-O file that Fledge could not read to take other computers' folders out of its run paths."
        [arch, binary.rpaths.grep_v(LOADER_RELATIVE)]
      end
      return [content, []] if gone.values.all?(&:empty?)

      [join(path, parts, gone), gone.values.flatten.uniq]
    end

    # The universal file of +parts+ with +gone+ (run paths by part) deleted
    # from each.
    private def join(path, parts, gone)
      name = File.basename(path)
      edited = parts.to_h do |arch, thin|
        [arch, gone.fetch(arch).empty? ? thin : InstallNameTool.edit(thin, *gone.fetch(arch).flat_map { |rpath| ["-delete_rpath", rpath] }, name:)]
      end
      UniversalFile.join(edited, name:)
    rescue Error => e
      raise Error, "#{path} is a Mach-O file that Fledge could not edit to take other computers' folders out of its run paths: #{e.message}"
    end

    # Whether +content+ is a universal Mach-O file, whose parts each list
    # their own run paths.
    private def universal?(content)
      Binary.format_of(content.byteslice(0, 8).to_s) == :macho && content.start_with?(Binary::UNIVERSAL)
    end

    private def elf(path, content)
      # Read before patchelf is asked, which follows whatever a damaged
      # file says. A file with nothing to drop needs no patchelf, and no
      # digest to keep it by, which would cost more than reading it did.
      return [content, []] if Binary::Elf.every_run_path(content, path).all?(RELATIVE)

      @done[Digest::SHA256.digest(content)] ||= rewritten(path, content)
    end

    private def rewritten(path, content)
      # Required here, where a build rewrites a file: code that loads
      # lib/ without the bundle, as .github/scripts/fetch_pin.rb does
      # through tasks/runtime_builder.rb, never needs the gem.
      require "patchelf"
      Dir.mktmpdir("fledge-run-paths") do |dir|
        file = File.join(dir, "file")
        File.binwrite(file, content)
        patcher = PatchELF::Patcher.new(file, on_error: :silent)
        runpath, taken = relative_folders(patcher.runpath)
        rpath, taken_rpath = relative_folders(patcher.rpath)
        next [content, []] unless runpath || rpath

        patcher.runpath = runpath if runpath
        patcher.rpath = rpath if rpath
        # The default saver, for a value it must grow, needs a new LOAD
        # segment that PatchELF 1.7.0 does not implement
        # (PatchELF::MM#new_load_method), and a compiler's ELF file may
        # leave no gap for it. The compatible saver writes a shorter
        # value over the old one in place, as NixOS's patchelf does, and
        # resizes the string table for OWN_FOLDER, the one value that may
        # be longer.
        patcher.save(patchelf_compatible: true)
        [File.binread(file), taken + taken_rpath]
      end
    rescue StandardError, NotImplementedError => e
      raise Error, "#{path} is an ELF file that Fledge could not read to take other computers' folders out of its run paths: #{e.message}"
    end

    # What a RUNPATH or RPATH that lists +listed+ should list instead,
    # or +nil+ when it needs no change: its relative folders, or
    # OWN_FOLDER when it has none; and the folders it loses.
    private def relative_folders(listed)
      return [nil, []] unless listed

      folders = listed.split(":")
      kept = folders.grep(RELATIVE)
      return [nil, []] if kept == folders

      [(kept.empty? ? [OWN_FOLDER] : kept).join(":"), folders - kept]
    end
  end
end
