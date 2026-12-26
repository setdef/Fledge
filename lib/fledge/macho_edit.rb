# frozen_string_literal: true

require_relative "binary"
require_relative "error"

module Fledge
  # Changes a Mach-O file's load commands with the ruby-macho gem and signs
  # the result ad hoc, on every system, so that one file edited anywhere
  # gives the same bytes.
  #
  # Apple Silicon runs only signed code, and an edit breaks a signature.
  # A universal file is edited a part at a time, since its parts may list
  # different run paths, and each part is signed.
  #
  # Use it for every change <tt>fledge build</tt> makes to a Mach-O file
  # (Fledge::ShippedLibraries, Fledge::RunPaths).
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   Fledge::MachoEdit.delete_run_paths(bytes, ["/opt/homebrew/lib"], name: "xml.bundle")
  #--
  # SPDX-SnippetEnd
  #++
  module MachoEdit
    # The most entries a signature's index is read for: codesign writes a
    # handful.
    BLOBS = 64

    # +content+, a Mach-O file, without the run paths that the block picks,
    # and those it took out. Returns +content+ itself when it takes none.
    # +name+ is the file's name.
    def self.delete_run_paths(content, name:, &dropped)
      gone = [] # : Array[String]
      edited = edit(content, name) do |part|
        found = part.rpaths.select { |rpath| dropped.call(Binary::Macho.text(rpath)) }.uniq
        found.each { |rpath| part.delete_rpath(rpath, uniq: true) }
        gone.concat(found.map { |rpath| Binary::Macho.text(rpath) })
        !found.empty?
      end
      [edited, gone.uniq]
    end

    # +content+, a Mach-O file, with each library it needs that +changes+
    # (old names and new) lists renamed, in the parts that need it.
    # Returns +content+ itself when no part does.
    def self.change_needed(content, changes, name:)
      edit(content, name) do |part|
        found = part.linked_dylibs.select { |library| changes.key?(Binary::Macho.text(library)) }
        found.each do |library|
          # ruby-macho renames one load command at a time, and a file may
          # list a library in several.
          part.change_install_name(library, changes.fetch(Binary::Macho.text(library))) while part.linked_dylibs.include?(library)
        end
        !found.empty?
      end
    end

    # +content+ with each part that the block changes signed again, or
    # +content+ itself when it changes none.
    private_class_method def self.edit(content, name) # :nodoc:
      parts = Binary::Macho.files(content, name)
      changed = parts.select { |part| yield part }
      return content if changed.empty?

      changed.each { |part| sign(part, name) }
      content.start_with?(Binary::UNIVERSAL) ? MachO::FatFile.new_from_machos(*parts).serialize : parts.first.serialize
    rescue Error
      raise
    rescue MachO::HeaderPadError
      raise Error, "#{name} has no room for longer load commands. Build it with -Wl,-headerpad_max_install_names."
    rescue => e
      raise Error, "#{name} could not be edited: #{e.message}"
    end

    # Signs +part+ ad hoc with the identifier of its old signature, or for
    # a file with none its name. The old signature is taken out first, so
    # that nothing else of it is read or kept, as codesign --force keeps
    # nothing.
    private_class_method def self.sign(part, name) # :nodoc:
      identifier = unsign(part, name) || File.basename(name)
      part.codesign!(identifier:)
    end

    private_class_method def self.unsign(part, name) # :nodoc:
      command = part.command(:LC_CODE_SIGNATURE).first or return
      from, size = command.dataoff, command.datasize
      data = part.serialize
      raise Error, "#{name} has a signature that does not end it" unless from + size <= data.bytesize && data.bytesize - from - size <= 15

      identifier = identifier(data.byteslice(from, size).to_s)
      data.slice!(from..)
      part.delete_command(command)
      identifier
    end

    # The identifier of the code directory in the signature +data+, or
    # +nil+ when it has none. Only that one blob is read: ruby-macho reads
    # every blob a signature lists, and the blobs they list.
    private_class_method def self.identifier(data) # :nodoc:
      magic, _, count = data.unpack("N3")
      return unless magic == MachO::CodeSigning::CSMAGIC_EMBEDDED_SIGNATURE && count.to_i <= BLOBS

      offset = Array.new(count.to_i) { |index| data.unpack("N2", offset: 12 + (index * 8)) }.assoc(MachO::CodeSigning::CSSLOT_CODEDIRECTORY)&.last
      offset && MachO::CodeSigning::CodeDirectory.new(data.byteslice(offset..).to_s).identifier
    end
  end
end
