# frozen_string_literal: true

require_relative "../error"
require_relative "tree"

module Fledge
  module WindowsResources
    # A 64-bit Windows program (PE32+), as Fledge's launchers are, whose
    # resources Fledge rewrites on any computer. The new resources go in a
    # section of their own after the last one, so that no other section
    # moves, and the old section stays, unused. Data after the last
    # section, such as a signature, would be cut off, so such a program is
    # refused, as is any other that couldn't be written whole.
    class Executable # :nodoc:
      # PE32+'s Magic, the offsets from the optional header's start of the
      # fields read or written, and a section header's size.
      PE32_PLUS = 0x20b
      SECTION_ALIGNMENT = 32
      SIZE_OF_IMAGE = 56
      SIZE_OF_HEADERS = 60
      CHECKSUM = 64
      DIRECTORY_COUNT = 108
      DIRECTORIES = 112
      SECTION_HEADER = 40

      # The data directories' places (Microsoft Learn, "PE Format").
      RESOURCES = 2
      CERTIFICATES = 4

      # A section of initialized data that can be read.
      CHARACTERISTICS = 0x4000_0040

      # A section header's fields that say where it lies.
      Section = Data.define(:header, :virtual_size, :address, :raw_size, :raw) # :nodoc:

      #--
      # SPDX-SnippetBegin
      # SPDX-License-Identifier: MIT
      # SPDX-SnippetCopyrightText: 2009-2020 Lars Christensen
      # SPDX-SnippetCopyrightText: 2020-2025 The OCRAN Committers Team
      # SPDX-SnippetComment: Ocran 1.5.1's lib/ocran/pe_resources.rb,
      #   PeResources#initialize, #parse_headers, #rva_to_offset, and
      #   #to_bytes. The port takes PE32+ alone, checks every read, refuses
      #   a signed or a cut-short program as well as one with data after
      #   its last section, and raises Fledge::Error naming the program.
      #++

      # The program in +bytes+, which a message calls +name+. Raises
      # Fledge::Error for a file that isn't a 64-bit Windows program, is
      # cut short, is signed, or has data after its last section.
      def initialize(bytes, name:)
        @bytes = bytes
        @name = name
        refuse("isn't a Windows program") unless @bytes.start_with?("MZ")
        @pe = read(0x3c, "V")
        refuse("isn't a Windows program") unless @bytes.byteslice(@pe, 4) == "PE\0\0".b
        @optional = @pe + 24
        refuse("isn't a 64-bit Windows program") unless read(@optional, "v") == PE32_PLUS

        table = @optional + read(@pe + 20, "v")
        @sections = Array.new(read(@pe + 6, "v")) { |index| section(table + (index * SECTION_HEADER)) }
        @table_end = table + (@sections.size * SECTION_HEADER)
        check_whole
      end

      # The program's resources. Raises Fledge::Error when it has none,
      # since a program Fledge writes keeps its manifest.
      def resources
        rva = directory(RESOURCES).first
        holder = @sections.find { |section| rva >= section.address && rva < section.address + section.raw_size }
        refuse("has no resources, so it has lost its manifest") unless holder

        Tree.read(@bytes.byteslice((holder.raw + (rva - holder.address))..).to_s, rva:, name: @name)
      end

      # The bytes of the program with +tree+ as its resources.
      def with_resources(tree)
        section_alignment, file_alignment = read(@optional + SECTION_ALIGNMENT, "V"), read(@optional + SECTION_ALIGNMENT + 4, "V")
        address = align(@sections.map { |section| section.address + [section.virtual_size, section.raw_size].max }.max.to_i, section_alignment)
        data = tree.section(address)
        raw = align(data_end, file_alignment)
        raw_size = align(data.bytesize, file_alignment)
        out = @bytes.ljust(raw, "\0".b) + data + ("\0".b * (raw_size - data.bytesize))
        rename_old_section(out)
        out[@table_end, SECTION_HEADER] = [".rsrc".b, data.bytesize, address, raw_size, raw, 0, 0, 0, 0, CHARACTERISTICS].pack("a8VVVVVVvvV")
        out[@pe + 6, 2] = [@sections.size + 1].pack("v")
        out[@optional + SIZE_OF_IMAGE, 4] = [align(address + data.bytesize, section_alignment)].pack("V")
        # Windows checks no program's checksum, and signing writes it anew.
        out[@optional + CHECKSUM, 4] = [0].pack("V")
        out[@optional + DIRECTORIES + (RESOURCES * 8), 8] = [address, data.bytesize].pack("VV")
        out
      end

      #--
      # SPDX-SnippetEnd
      #++

      private def check_whole
        refuse("is signed, and Fledge writes a program's icon and version before it is signed") unless directory(CERTIFICATES) == [0, 0]
        refuse("has no room in its headers for another section") if @table_end + SECTION_HEADER > read(@optional + SIZE_OF_HEADERS, "V")

        raw = align(data_end, read(@optional + SECTION_ALIGNMENT + 4, "V"))
        refuse("is cut short: its sections end past the file's end") if @bytes.bytesize < data_end
        refuse("has #{@bytes.bytesize - raw} bytes after its last section, which rewriting it would lose") if @bytes.bytesize > raw
      end

      # Where the last section's data ends in the file.
      private def data_end
        @sections.map { |section| section.raw + section.raw_size }.max.to_i
      end

      private def directory(place)
        return [0, 0] unless place < read(@optional + DIRECTORY_COUNT, "V")

        at = @optional + DIRECTORIES + (place * 8)
        [read(at, "V"), read(at + 4, "V")]
      end

      private def section(header)
        virtual_size, address, raw_size, raw = Array.new(4) { |index| read(header + 8 + (index * 4), "V") } #: [Integer, Integer, Integer, Integer]
        Section.new(header:, virtual_size:, address:, raw_size:, raw:)
      end

      # The old resource section keeps its place, under another name.
      private def rename_old_section(out)
        rva = directory(RESOURCES).first
        old = @sections.find { |section| section.address == rva }
        out[old.header, 8] = ".rsrc_o".b.ljust(8, "\0".b) if old
      end

      private def read(offset, format)
        (@bytes.unpack1(format, offset:) #: Integer?
        ) || refuse("is cut short: its headers end past the file's end")
      rescue ArgumentError
        refuse("is cut short: its headers end past the file's end")
      end

      private def align(value, to)
        (value + to - 1) / to * to
      end

      private def refuse(why)
        raise Error, "#{@name} #{why}, so Fledge can't rewrite it whole"
      end
    end
  end
end
