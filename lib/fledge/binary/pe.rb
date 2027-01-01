# frozen_string_literal: true

require_relative "../error"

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

      # The most entries an import table is read for.
      ENTRIES = 4096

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

        image = Image.new(bytes)
        raise Unsound, "it has more sections than Windows loads" if image.section_count > SECTIONS

        read(bytes, image)
      rescue Unsound => e
        raise Error, "#{name} is a damaged PE file: #{e.message}"
      rescue
        raise Error, "#{name} is a damaged PE file: its headers or tables don't fit one another"
      end

      private_class_method def self.read(bytes, image) # :nodoc:
        machine = image.machine
        Binary.new(format: :pe, needed: (names(image, IMPORTS) + names(image, DELAYED)).uniq, rpaths: [], assemblies: assemblies(bytes),
          macos_minimum: nil, symbol_versions: {}, subsystem: image.subsystem, soname: nil,
          architectures: [MACHINES.fetch(machine) { "machine 0x#{machine.to_s(16)}" }], systems: [],
          program: image.characteristics.nobits?(DLL), extension_names: extension_names(image))
      end

      # The assemblies the file's manifest names: a manifest is XML that a
      # resource holds, so its text is in the file's bytes, as strings(1)
      # finds it.
      private_class_method def self.assemblies(bytes) # :nodoc:
        bytes.scan(Binary::ASSEMBLY).flatten.map(&:to_s).uniq
      end

      # The DLLs the entries of +table+ name, up to the one with no name,
      # which closes it.
      private_class_method def self.names(image, table) # :nodoc:
        start = image.table(table.fetch(:directory)) or return []
        found = [] # : Array[String]
        ENTRIES.times do |index|
          entry = start + (index * table.fetch(:size))
          address = image.read(entry + table.fetch(:name), "V")
          return found if address.zero?

          address = image.relative(address) if table == DELAYED && image.read(entry, "V").even?
          found << image.name(image.place(address))
        end
        raise Unsound, "a table of the DLLs it imports has no end"
      end

      # NAME for each function <tt>Init_NAME</tt> that the file exports. Nothing
      # can find a function by its name in a table that can't be read, so such a
      # file has none, and may still load.
      private_class_method def self.extension_names(image) # :nodoc:
        table = image.table(EXPORTS.fetch(:directory)) or return []
        count = image.read(table + EXPORTS.fetch(:count), "V")
        return [] if count.zero? || count > EXPORTED

        names = image.place(image.read(table + EXPORTS.fetch(:names), "V"))
        places = Array.new(count) { |index| image.place(image.read(names + (index * 4), "V")) }
        places.select { |place| image.begins?(place, INIT) }.map { |place| image.name(place).delete_prefix(INIT) }
      rescue Unsound
        []
      end
    end
  end
end

require_relative "pe/image"
