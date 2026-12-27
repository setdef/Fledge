# frozen_string_literal: true

module Fledge
  module Rpm
    # One of an .rpm's two headers: values by tag, each of one of the types
    # that rpm gives the tag, and a trailer that tells rpm which of them the
    # package was written with (rpm's docs/manual/format_header.md).
    class Header # :nodoc:
      MAGIC = [0x8E, 0xAD, 0xE8, 1, 0, 0, 0, 0].pack("C*").freeze

      # How rpm numbers each type, how +pack+ writes a value of it, and the
      # bytes that its first value is aligned to.
      Type = Data.define(:number, :template, :width)
      SHORT = Type.new(number: 3, template: "n*", width: 2)
      INTEGER = Type.new(number: 4, template: "N*", width: 4)
      STRING = Type.new(number: 6, template: nil, width: 1)
      BINARY = Type.new(number: 7, template: nil, width: 1)
      STRINGS = Type.new(number: 8, template: nil, width: 1)
      TRANSLATED = Type.new(number: 9, template: nil, width: 1)

      # A header whose trailer has the tag +region+.
      def initialize(region)
        @region = region
        @entries = {} # : Hash[Integer, [Type, Integer, String]]
      end

      def integers(tag, values)
        @entries[tag] = [INTEGER, values.size, values.pack(INTEGER.template.to_s)]
      end

      def shorts(tag, values)
        @entries[tag] = [SHORT, values.size, values.pack(SHORT.template.to_s)]
      end

      def string(tag, value)
        @entries[tag] = [STRING, 1, ended(value)]
      end

      def strings(tag, values)
        @entries[tag] = [STRINGS, values.size, values.map { |value| ended(value) }.join]
      end

      # A text that a package can have in several languages, in the first
      # of them.
      def translated(tag, value)
        @entries[tag] = [TRANSLATED, 1, ended(value)]
      end

      def binary(tag, bytes)
        @entries[tag] = [BINARY, bytes.bytesize, bytes]
      end

      # The header's bytes: how many entries it has and how long their data
      # is, an index entry for each in the order of the tags, and the data.
      def to_s
        index = +"".b
        data = +"".b
        @entries.sort.each do |tag, (type, count, bytes)|
          data << ("\0" * (-data.bytesize % type.width))
          index << entry(tag, type, data.bytesize, count)
          data << bytes
        end
        trailer = data.bytesize
        entries = @entries.size + 1
        data << entry(@region, BINARY, -16 * entries, 16)
        "#{MAGIC}#{[entries, data.bytesize].pack('N2')}#{entry(@region, BINARY, trailer, 16)}#{index}#{data}".b
      end

      private def entry(tag, type, offset, count)
        [tag, type.number, offset, count].pack("NNl>N")
      end

      private def ended(value)
        "#{value}\0".b
      end
    end
  end
end
