# frozen_string_literal: true

require_relative "../../portable_executable"

module Fledge
  class Binary
    module Pe
      # A PE file as Windows maps it into a process, where its tables give
      # addresses and not places in the file.
      class Image # :nodoc:
        # The longest name read.
        NAME = 512

        def initialize(bytes)
          @bytes = bytes
          @headers = PortableExecutable.new(bytes) { |why| raise Unsound, "it #{why}" }
        end

        def section_count
          read(@headers.signature + 6, "v")
        end

        def machine
          read(@headers.signature + 4, "v")
        end

        def characteristics
          read(@headers.signature + 22, "v")
        end

        def subsystem
          read(@headers.optional + 68, "v")
        end

        # Where in the file the table of the data directory at +directory+
        # begins, or +nil+ for a file without one.
        def table(directory)
          address = @headers.directory(directory).first
          place(address) unless address.zero?
        end

        # Where in the file the image holds +address+.
        def place(address)
          section = @headers.sections.find { |each| address >= each.address && address < each.address + each.raw_size }
          raise Unsound, "it points outside its sections" unless section

          section.raw + (address - section.address)
        end

        # +address+ from the start of the image, which a delay import table of
        # the oldest kind gives from the start of the process's memory.
        def relative(address)
          address - (@headers.plus? ? read(@headers.optional + 24, "Q<") : read(@headers.optional + 28, "V"))
        end

        def read(place, format)
          @headers.read(place, format)
        end

        # Whether the name at +place+ begins with +prefix+.
        def begins?(place, prefix)
          @bytes.byteslice(place, prefix.bytesize) == prefix
        end

        # The name at +place+.
        def name(place)
          held = @bytes.byteslice(place, NAME).to_s
          length = held.index("\0")
          raise Unsound, "a name in one of its tables has no end" unless length&.positive?

          held.byteslice(0, length).to_s.force_encoding(Encoding::UTF_8).scrub
        end
      end
    end
  end
end
