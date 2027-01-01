# frozen_string_literal: true

require_relative "../error"
require_relative "../portable_executable"

module Fledge
  class Binary
    module Pe # :nodoc:
      # A header's Machine, by Fledge::Platform#cpu's names.
      MACHINES = { 0x8664 => "x86_64", 0xaa64 => "aarch64", 0x14c => "i386", 0x1c4 => "arm" }.freeze

      # The bit of a header's Characteristics that says the file is a DLL
      # (IMAGE_FILE_DLL).
      DLL = 0x2000

      # The most sections Windows loads a file with.
      SECTIONS = 96

      # The most entries an import table is read for, and the longest name.
      ENTRIES = 4096
      NAME = 512

      # The import and delay import tables: their data directories, the
      # size of an entry, and where in it the DLL's name is.
      IMPORTS = { directory: 1, size: 20, name: 12 }.freeze
      DELAYED = { directory: 13, size: 32, name: 4 }.freeze

      # The export table: its data directory, and where in it the count of its
      # names and the address of their table are.
      EXPORTS = { directory: 0, count: 24, names: 32 }.freeze

      # The most names an export table can have, since each has a 16-bit
      # ordinal.
      EXPORTED = 65_536

      # What the name of the function that starts a Ruby extension begins with.
      INIT = "Init_"

      # Why a file is damaged.
      class Unsound < StandardError # :nodoc:
      end

      # What the headers and import tables of +bytes+, called +name+, say,
      # or +nil+ for a file of text that only begins as a program does.
      def self.binary(bytes, name)
        bytes = bytes.b
        return unless bytes.byteslice(0, 64).to_s.include?("\0")

        headers = PortableExecutable.new(bytes) { |why| raise Unsound, "it #{why}" }
        raise Unsound, "it has more sections than Windows loads" if headers.read(headers.signature + 6, "v") > SECTIONS

        read(bytes, headers)
      rescue Unsound => e
        raise Error, "#{name} is a damaged PE file: #{e.message}"
      rescue
        raise Error, "#{name} is a damaged PE file: its headers or tables don't fit one another"
      end

      private_class_method def self.read(bytes, headers) # :nodoc:
        machine = headers.read(headers.signature + 4, "v")
        Binary.new(format: :pe, needed: (names(bytes, headers, IMPORTS) + names(bytes, headers, DELAYED)).uniq, rpaths: [], assemblies: assemblies(bytes),
          macos_minimum: nil, symbol_versions: {}, subsystem: headers.read(headers.optional + 68, "v"), soname: nil,
          architectures: [MACHINES.fetch(machine) { "machine 0x#{machine.to_s(16)}" }], systems: [],
          program: headers.read(headers.signature + 22, "v").nobits?(DLL),
          extension_names: extension_names(bytes, headers))
      end

      # The assemblies the file's manifest names: a manifest is XML that a
      # resource holds, so its text is in the file's bytes, as strings(1)
      # finds it.
      private_class_method def self.assemblies(bytes) # :nodoc:
        bytes.scan(Binary::ASSEMBLY).flatten.map(&:to_s).uniq
      end

      # The DLLs the entries of +table+ name, up to the one with no name,
      # which closes it.
      private_class_method def self.names(bytes, headers, table) # :nodoc:
        address = headers.directory(table.fetch(:directory)).first
        return [] if address.zero?

        start = offset(headers, address)
        found = [] # : Array[String]
        ENTRIES.times do |index|
          entry = start + (index * table.fetch(:size))
          at = headers.read(entry + table.fetch(:name), "V")
          return found if at.zero?

          at = from_address(headers, at) if table == DELAYED && headers.read(entry, "V").even?
          found << name_at(bytes, offset(headers, at))
        end
        raise Unsound, "a table of the DLLs it imports has no end"
      end

      # NAME for each function <tt>Init_NAME</tt> that the file exports. Nothing
      # can find a function by its name in a table that can't be read, so such a
      # file has none, and may still load.
      private_class_method def self.extension_names(bytes, headers) # :nodoc:
        address = headers.directory(EXPORTS.fetch(:directory)).first
        return [] if address.zero?

        table = offset(headers, address)
        count = headers.read(table + EXPORTS.fetch(:count), "V")
        return [] if count.zero? || count > EXPORTED

        names = offset(headers, headers.read(table + EXPORTS.fetch(:names), "V"))
        places = Array.new(count) { |index| offset(headers, headers.read(names + (index * 4), "V")) }
        places.select { |place| bytes.byteslice(place, INIT.bytesize) == INIT }.map { |place| name_at(bytes, place).delete_prefix(INIT) }
      rescue Unsound
        []
      end

      # The offset in the image of +address+, which a delay import table
      # of the oldest kind gives in place of one.
      private_class_method def self.from_address(headers, address) # :nodoc:
        base = headers.plus? ? headers.read(headers.optional + 24, "Q<") : headers.read(headers.optional + 28, "V")
        address - base
      end

      # Where in the file the image holds +address+.
      private_class_method def self.offset(headers, address) # :nodoc:
        section = headers.sections.find { |each| address >= each.address && address < each.address + each.raw_size }
        raise Unsound, "it points outside its sections" unless section

        section.raw + (address - section.address)
      end

      private_class_method def self.name_at(bytes, offset) # :nodoc:
        held = bytes.byteslice(offset, NAME).to_s
        length = held.index("\0")
        raise Unsound, "the name of a DLL it imports has no end" unless length&.positive?

        held.byteslice(0, length).to_s.force_encoding(Encoding::UTF_8).scrub
      end
    end
  end
end
