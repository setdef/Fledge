# frozen_string_literal: true

require "stringio"
require_relative "../error"

module Fledge
  class Binary
    module Elf # :nodoc:
      MACHINES = { 3 => "i386", 40 => "arm", 62 => "x86_64", 183 => "aarch64" }.freeze

      # The most entries a dynamic section is read for: a linker writes a
      # few dozen, and one more for each library needed.
      TAGS = 65_536

      # The most libraries a file is read for the versions it needs of.
      LIBRARIES = 4096

      # The most reads a file is given. Facts of a sound one take some
      # hundreds, and tables that lead round in circles would take for ever.
      READS = 100_000

      # The binding of a weak symbol (STB_WEAK), which a file loads without.
      WEAK = 2

      VERSION = /\A([A-Z]+)_(\d+(?:\.\d+)*)\z/

      # Why a file is damaged, in this reader's words. What elftools raises
      # says where in itself it stopped, which tells a developer nothing.
      class Unsound < StandardError # :nodoc:
      end

      # The stream elftools reads a file through, which ends the reading of
      # a file that asks for more reads than any sound one does.
      class Bounded < StringIO # :nodoc:
        def initialize(bytes)
          super
          @left = READS
        end

        def read(*)
          @left -= 1
          raise Unsound, "its tables lead round in circles" if @left.negative?

          super
        end
      end

      # What the dynamic section of the ELF file +bytes+, called +name+,
      # says.
      def self.binary(bytes, name)
        reading(bytes, name) do |elf, dynamic|
          soname = dynamic && named(dynamic.tag_by_type(:soname))
          Binary.new(format: :elf, needed: dynamic ? needed(dynamic) : [], rpaths: dynamic ? run_paths(dynamic) : [], assemblies: [],
            macos_minimum: nil, symbol_versions: dynamic ? symbol_versions(dynamic) : {}, subsystem: nil,
            soname:, architectures: [machine(elf)], systems: [],
            program: soname.nil? && !elf.segment_by_type(:interp).nil?, extension_names: [])
        end
      end

      # Every folder of every RUNPATH and RPATH of the file, which is more
      # than #binary gives: a loader ignores an RPATH beside a RUNPATH, and
      # an app ships neither's folders of another computer.
      def self.every_run_path(bytes, name)
        reading(bytes, name) do |_, dynamic|
          next [] unless dynamic

          [:runpath, :rpath].flat_map { |type| dynamic.tags_by_type(type).flat_map { |tag| named(tag).to_s.split(":") } }
        end
      end

      # The names of the dynamic symbols of the ELF file +bytes+, called
      # +name+: those it takes from elsewhere and can't load without, which
      # no weak one is, and those it defines. nil for a file with none, such
      # as a static program.
      def self.symbols(bytes, name)
        reading(bytes, name) do |elf, _|
          table = elf.section_by_name(".dynsym") or next
          named = table.symbols.reject { |symbol| symbol.name.empty? }
          taken, defined = named.partition { |symbol| symbol.header.st_shndx.to_i.zero? }
          needed = taken.reject { |symbol| symbol.header.st_info.to_i >> 4 == WEAK }
          [needed.map { |symbol| text(symbol.name) }, defined.map { |symbol| text(symbol.name) }]
        end
      end

      private_class_method def self.reading(bytes, name) # :nodoc:
        require "elftools"

        elf = ELFTools::ELFFile.new(Bounded.new(bytes.b))
        check_tables(elf, bytes.bytesize)
        yield elf, elf.segment_by_type(:dynamic)
      rescue Unsound => e
        raise Error, "#{name} is a damaged ELF file: #{e.message}"
      rescue
        raise Error, "#{name} is a damaged ELF file: its headers or tables don't fit one another"
      end

      # elftools makes room for as many headers as a file says it has, so
      # a count the file can't hold is refused before it is asked for them.
      private_class_method def self.check_tables(elf, size) # :nodoc:
        header = elf.header
        fits = -> (offset, count, each) { count.zero? || offset + (count * [each, 32].max) <= size }
        raise Unsound, "its program headers lie past its end" unless fits.call(header.e_phoff.to_i, elf.num_segments, header.e_phentsize.to_i)
        raise Unsound, "its section headers lie past its end" unless header.e_shoff.to_i.zero? || fits.call(header.e_shoff.to_i, elf.num_sections, header.e_shentsize.to_i)

        elf.segments_by_type(:load) do |load|
          raise Unsound, "it is cut short" if load.header.p_offset.to_i + load.header.p_filesz.to_i > size
        end
        check_dynamic(elf, size)
      end

      # elftools reads a dynamic section up to its closing entry, wherever
      # that is, so the entry has to be inside the section, and near.
      private_class_method def self.check_dynamic(elf, size) # :nodoc:
        dynamic = elf.segment_by_type(:dynamic) or return
        from, length = dynamic.header.p_offset.to_i, dynamic.header.p_filesz.to_i
        raise Unsound, "its dynamic section lies past its end" if from + length > size

        word = elf.elf_class / 8
        elf.stream.pos = from
        entries = elf.stream.read([length, TAGS * word * 2].min).to_s
        closed = (0...(entries.bytesize / (word * 2))).any? { |entry| entries.byteslice(entry * word * 2, word).to_s.count("\0") == word }
        raise Unsound, "its dynamic section has no closing entry" unless closed
      end

      private_class_method def self.needed(dynamic) # :nodoc:
        dynamic.tags_by_type(:needed).map { |tag| named(tag).to_s }.uniq
      end

      private_class_method def self.run_paths(dynamic) # :nodoc:
        named(dynamic.tag_by_type(:runpath) || dynamic.tag_by_type(:rpath)).to_s.split(":")
      end

      # The name a tag gives, which a file whose string table lies past
      # its end has none of.
      private_class_method def self.named(tag) # :nodoc:
        return nil unless tag

        text(tag.name)
      end

      private_class_method def self.text(name) # :nodoc:
        raise Unsound, "a name lies past its end" unless name

        name.dup.force_encoding(Encoding::UTF_8).scrub
      end

      # The newest version of each family, such as GLIBC, that the file
      # needs of a library.
      private_class_method def self.symbol_versions(dynamic) # :nodoc:
        count = dynamic.tag_by_type(:verneednum)
        raise Unsound, "it counts more versions than it can hold" if count && count.header.d_val.to_i > LIBRARIES

        newest(dynamic.version_requirements.flat_map { |requirement| requirement.versions.map { |version| text(version.name) } })
      end

      # The newest number of each family among +names+, such as
      # <tt>GLIBC_2.34</tt>. A name with no dotted number, such as
      # <tt>CXXABI_TM_1</tt>, is no version.
      def self.newest(names)
        found = names.filter_map { |name| (match = VERSION.match(name)) && [match[1].to_s, match[2].to_s] } # : Array[[String, String]]
        found.group_by(&:first).transform_values { |pairs| pairs.map(&:last).max_by { |number| Gem::Version.new(number) }.to_s }
      end

      # The processor the file's header gives, as file(1) reads it, so
      # that every computer names it, whichever it has itself.
      private_class_method def self.machine(elf) # :nodoc:
        MACHINES.fetch(elf.header.e_machine.to_i) { |machine| "e_machine #{machine}" }
      end
    end
  end
end
