# frozen_string_literal: true

require "tmpdir"
require_relative "../binary"
require_relative "../entry"
require_relative "../error"

module Fledge
  class NativeBuild
    # The RUNPATH and RPATH of the ELF files a gem's build wrote, with the
    # folders of the build's computer taken out.
    #
    # mkmf links every extension with the runtime's library folder in its
    # RUNPATH (<tt>-Wl,-rpath,$(libdir)</tt>, from RbConfig's RPATHFLAG),
    # and the build unpacked that runtime into a folder of the
    # developer's computer, so the extension would carry that path to every
    # computer the app goes to, where Linux's loader searches it first for
    # a library the extension needs. A Rakefile's or Cargo's build may add
    # one too.
    module RunPaths # :nodoc:
      # The one folder a file keeps when every folder it listed was
      # absolute: its own, which the loader reads from the file's place.
      # PatchELF cannot remove the tag, and no loader reads this as
      # anything else.
      OWN_FOLDER = "$ORIGIN"

      # A run path the loader reads from the file's own place:
      # <tt>$ORIGIN</tt> or <tt>${ORIGIN}</tt>, alone or followed by a
      # path.
      RELATIVE = %r{\A\$(?:ORIGIN|\{ORIGIN\})(?:/|\z)}

      # +entries+, with each ELF file's RUNPATH and RPATH holding only the
      # folders relative to the file, in the order it listed them. A file
      # with nothing to take out is returned as it is. Raises
      # Fledge::Error naming a file PatchELF cannot read.
      def self.relative(entries)
        entries.map { |entry| (entry.type == :file && elf?(entry)) ? clean(entry) : entry }
      end

      private_class_method def self.elf?(entry)
        Binary.format_of(entry.content.to_s.byteslice(0, 8).to_s) == :elf
      end

      private_class_method def self.clean(entry)
        # Required here, where a build rewrites a file: code that loads
        # lib/ without the bundle, as .github/scripts/fetch_pin.rb does
        # through tasks/runtime_builder.rb, never needs the gem.
        require "patchelf"
        Dir.mktmpdir("fledge-run-paths") do |dir|
          path = File.join(dir, "file")
          File.binwrite(path, entry.content.to_s)
          patcher = PatchELF::Patcher.new(path, on_error: :silent)
          runpath = relative_folders(patcher.runpath)
          rpath = relative_folders(patcher.rpath)
          next entry unless runpath || rpath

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
          entry.with(content: File.binread(path))
        end
      rescue StandardError, NotImplementedError => e
        raise Error, "#{entry.path} is an ELF file that Fledge could not read to take the build computer's folders out of its run paths: #{e.message}"
      end

      # What a RUNPATH or RPATH that lists +listed+ should list instead,
      # or +nil+ when it needs no change: its relative folders, or
      # OWN_FOLDER when it has none.
      private_class_method def self.relative_folders(listed)
        return nil unless listed

        folders = listed.split(":")
        kept = folders.grep(RELATIVE)
        (kept == folders) ? nil : (kept.empty? ? [OWN_FOLDER] : kept).join(":")
      end
    end
  end
end
