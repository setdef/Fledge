# frozen_string_literal: true

module Fledge
  # The headers of a Windows program or DLL (Microsoft Learn, "PE
  # Format"): where its sections lie and its data directories point. Every
  # read is checked against the file, and what can't be read is refused in
  # the words of whoever reads, by the block it is made with.
  class PortableExecutable # :nodoc:
    # The optional header's Magic for PE32+, a 64-bit program.
    PE32_PLUS = 0x20b

    SECTION_HEADER = 40

    # The offsets from the optional header's start of the data
    # directories' count and first entry, for PE32+ and PE32.
    DIRECTORY_COUNT = { true => 108, false => 92 }.freeze
    DIRECTORIES = { true => 112, false => 96 }.freeze

    # A section header's fields that say where it lies.
    Section = Data.define(:header, :virtual_size, :address, :raw_size, :raw) # :nodoc:

    attr_reader :signature, :optional

    #--
    # SPDX-SnippetBegin
    # SPDX-License-Identifier: MIT
    # SPDX-SnippetCopyrightText: 2009-2020 Lars Christensen
    # SPDX-SnippetCopyrightText: 2020-2025 The OCRAN Committers Team
    # SPDX-SnippetComment: Ocran 1.5.1's lib/ocran/pe_resources.rb,
    #   PeResources#parse_headers. The port reads PE32 and PE32+ headers
    #   and checks every read.
    #++
    def initialize(bytes, &refusal)
      @bytes = bytes
      @refusal = refusal
      refuse("isn't a Windows program") unless bytes.start_with?("MZ")
      @signature = read(0x3c, "V")
      refuse("isn't a Windows program") unless bytes.byteslice(@signature, 4) == "PE\0\0".b
      @optional = @signature + 24
    end

    def plus?
      read(optional, "v") == PE32_PLUS
    end

    def sections
      @sections ||= Array.new(read(signature + 6, "v")) { |index| section(table + (index * SECTION_HEADER)) }
    end

    # Where the section headers end.
    def table_end
      table + (sections.size * SECTION_HEADER)
    end

    # The address and size of the data directory at +place+, or zeros for
    # one past those the file has.
    def directory(place)
      return [0, 0] unless place < read(optional + DIRECTORY_COUNT.fetch(plus?), "V")

      at = directory_entry(place)
      [read(at, "V"), read(at + 4, "V")]
    end

    # Where in the file the data directory at +place+ is listed.
    def directory_entry(place)
      optional + DIRECTORIES.fetch(plus?) + (place * 8)
    end

    def read(offset, format)
      (@bytes.unpack1(format, offset:) #: Integer?
      ) || refuse("is cut short: its headers end past the file's end")
    rescue ArgumentError
      refuse("is cut short: its headers end past the file's end")
    end

    private def table
      optional + read(signature + 20, "v")
    end

    private def section(header)
      virtual_size, address, raw_size, raw = Array.new(4) { |index| read(header + 8 + (index * 4), "V") } #: [Integer, Integer, Integer, Integer]
      Section.new(header:, virtual_size:, address:, raw_size:, raw:)
    end

    #--
    # SPDX-SnippetEnd
    #++

    private def refuse(why)
      @refusal.call(why)
      raise ArgumentError, "a refusal has to raise: #{why}"
    end
  end
end
