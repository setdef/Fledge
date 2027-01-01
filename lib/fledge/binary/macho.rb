# frozen_string_literal: true

require_relative "../error"

module Fledge
  class Binary
    module Macho # :nodoc:
      # The processor Fledge's Mac and iOS apps run on, whose part of a
      # universal file is the one an app loads.
      APP_CPU = "aarch64"

      # By the name ruby-macho gives a cputype, the processor's name in
      # Binary#architectures. An arm64e file's is arm64 too, with a subtype
      # of E.
      CPUS = { x86_64: "x86_64", arm64: "aarch64", i386: "i386", arm: "arm" }.freeze

      # The most load commands a part is read for. A linker writes dozens,
      # and one more for each library needed, and ruby-macho makes an object
      # of each.
      COMMANDS = 16_384

      # The load commands that name a dylib the loader must find
      # (Apple's mach-o/loader.h).
      DYLIB_COMMANDS = %i[LC_LOAD_DYLIB LC_LOAD_WEAK_DYLIB LC_REEXPORT_DYLIB LC_LAZY_LOAD_DYLIB LC_LOAD_UPWARD_DYLIB].freeze

      # The system each of LC_BUILD_VERSION's platforms is (mach-o/loader.h),
      # as Fledge::Platform#os names it: macOS, and iOS on a phone and in the
      # Simulator.
      SYSTEMS = { 1 => "darwin", 2 => "ios", 7 => "ios" }.freeze

      # The commands that name the system in files linked for its older
      # versions, in LC_BUILD_VERSION's place.
      OLDER_SYSTEMS = { LC_VERSION_MIN_MACOSX: "darwin", LC_VERSION_MIN_IPHONEOS: "ios", LC_VERSION_MIN_TVOS: "tvos", LC_VERSION_MIN_WATCHOS: "watchos" }.freeze

      # Why a file is damaged, in this reader's words. What ruby-macho raises
      # says where in itself it stopped, which tells a developer nothing.
      class Unsound < StandardError # :nodoc:
      end

      # What the load commands of the Mach-O file +bytes+, called +name+,
      # say.
      def self.binary(bytes, name)
        reading(bytes.b, name) do |parts, processors|
          next Binary.archive unless parts

          Binary.new(format: :macho, needed: parts.flat_map { |part| needed(part) }.uniq, rpaths: parts.flat_map { |part| run_paths(part) },
            assemblies: [], macos_minimum: newest(parts, "darwin", :LC_VERSION_MIN_MACOSX), symbol_versions: {}, subsystem: nil,
            soname: parts.filter_map { |part| soname(part) }.first, architectures: processors,
            systems: parts.flat_map { |part| systems(part) }.uniq,
            program: parts.any? { |part| part.filetype == :execute }, extension_names: [])
        end
      end

      # The oldest iOS the file says it runs on, as MAJOR.MINOR, or +nil+.
      def self.ios_minimum(bytes, name)
        reading(bytes.b, name) { |parts, _| parts && newest(parts, "ios", nil) }
      end

      # Every part of the file, as ruby-macho reads it, for an edit: none
      # for a static library.
      def self.files(bytes, name)
        reading(bytes.b, name, every: true) { |parts, _| parts.to_a }
      end

      # +string+, a name ruby-macho read, as text.
      def self.text(string)
        string.to_s.dup.force_encoding(Encoding::UTF_8).scrub
      end

      # Yields the parts an app loads, or +nil+ for static libraries, and
      # the processors the file holds code for.
      private_class_method def self.reading(bytes, name, every: false) # :nodoc:
        require "macho"

        slices, processors = bytes.start_with?(UNIVERSAL) ? universal(bytes, every) : [[bytes], nil]
        parts = slices.map { |slice| part(slice) } unless slices.all? { |slice| slice.start_with?(*MAGICS.fetch(:archive)) }
        yield parts, processors || parts.to_a.map { |part| processor(part.header.cputype) }
      rescue Unsound => e
        raise Error, "#{name} is a damaged Mach-O file: #{e.message}"
      rescue
        raise Error, "#{name} is a damaged Mach-O file: its header or load commands don't fit one another"
      end

      # The bytes of each part an app loads, and the processors of all. The
      # table is checked first, since each part it lists is copied.
      private_class_method def self.universal(bytes, every) # :nodoc:
        size = MachO::Headers::FatArch.bytesize
        table = Array.new(bytes.unpack1("N", offset: 4).to_i) do |index|
          MachO::Headers::FatArch.new_from_bin(:big, bytes.byteslice(8 + (index * size), size))
        end
        raise Unsound, "its parts lie past its end" unless table.all? { |part| part.offset + part.size <= bytes.bytesize }
        raise Unsound, "its parts add up to more than it holds" if table.sum(&:size) > bytes.bytesize

        processors = table.map { |part| processor(part.cputype) }
        apps = table.zip(processors).filter_map { |part, cpu| part if cpu == APP_CPU }
        [((every || apps.empty?) ? table : apps).map { |part| bytes.byteslice(part.offset, part.size).to_s }, processors.uniq]
      end

      private_class_method def self.part(bytes) # :nodoc:
        little = MachO::Utils.little_magic?(bytes.unpack1("N").to_i)
        raise Unsound, "it counts more load commands than a sound file has" if bytes.unpack1(little ? "V" : "N", offset: 16).to_i > COMMANDS

        MachO::MachOFile.new_from_bin(bytes, permissive: true)
      end

      private_class_method def self.processor(cputype) # :nodoc:
        type = MachO::Headers::CPU_TYPES[cputype]
        CPUS.fetch(type) { type ? type.to_s : "cputype #{cputype}" }
      end

      private_class_method def self.needed(part) # :nodoc:
        DYLIB_COMMANDS.flat_map { |command| part.command(command) }.sort_by(&:offset).map { |command| text(command.name) }
      end

      private_class_method def self.run_paths(part) # :nodoc:
        part.command(:LC_RPATH).map { |command| text(command.path) }
      end

      private_class_method def self.soname(part) # :nodoc:
        command = part.command(:LC_ID_DYLIB).first
        command && text(command.name)
      end

      private_class_method def self.systems(part) # :nodoc:
        built = part.command(:LC_BUILD_VERSION).map { |command| SYSTEMS.fetch(command.platform) { "platform #{command.platform}" } }
        built + OLDER_SYSTEMS.filter_map { |command, system| system if part.command(command).any? }
      end

      # The newest version the parts say they need of +system+, by an
      # LC_BUILD_VERSION's minos or by the older command +older+.
      private_class_method def self.newest(parts, system, older) # :nodoc:
        versions = parts.flat_map do |part|
          built = part.command(:LC_BUILD_VERSION).filter_map { |command| command.minos if SYSTEMS[command.platform] == system }
          older ? built + part.command(older).map(&:version) : built
        end
        newest = versions.max or return nil

        "#{newest >> 16}.#{(newest >> 8) & 0xff}"
      end
    end
  end
end
