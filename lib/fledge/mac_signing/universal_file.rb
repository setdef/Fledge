# frozen_string_literal: true

require "tmpdir"
require_relative "../binary"
require_relative "../binary/macho"

module Fledge
  class MacSigning
    class UniversalFile # :nodoc:
      # How many bytes come before the table of parts, and how many a part has
      # there: its processor, that one's subtype, where the part begins, its
      # size, and its alignment as a power of 2 (<mach-o/fat.h>).
      HEADER, ROW = 8, 20

      # The coarsest alignment that Apple's lipo takes. A damaged table can ask
      # for gigabytes.
      MOST_ALIGNED = 15

      def self.at(path)
        new(path) if File.file?(path) && File.binread(path, Binary::UNIVERSAL.bytesize) == Binary::UNIVERSAL
      end

      def initialize(path)
        @path = path
      end

      # Each part has the file's name, since codesign identifies code that has
      # no identifier by its name.
      def change_parts
        Dir.mktmpdir("fledge-parts") do |work|
          whole = File.binread(@path)
          parts = Binary::Macho.files(whole, @path).each_with_index.map { |part, index| place(part.serialize, File.join(work, index.to_s)) }
          yield parts
          rewrite(join(whole, parts.map { |part| File.binread(part) }))
        end
      end

      # The order of the parts, and what the table says of each but for its
      # place, stay as codesign wrote them. ruby-macho's FatFile sorts the parts,
      # and leaves out what the table marks an arm64e part with.
      private def join(whole, parts)
        parts.each_with_index.with_object(whole.byteslice(0, HEADER + (parts.size * ROW)).to_s) do |(part, index), joined|
          row = HEADER + (index * ROW)
          align = [joined.unpack1("N", offset: row + 16).to_i, MOST_ALIGNED].min
          joined << ("\0" * (-joined.bytesize % (1 << align)))
          joined[row + 8, 8] = [joined.bytesize, part.bytesize].pack("N2")
          joined << part
        end
      end

      # A gem or a project can have a program that nobody may write, and the app
      # keeps it so.
      private def rewrite(bytes)
        mode = File.stat(@path).mode
        File.chmod(mode | 0o200, @path)
        File.binwrite(@path, bytes)
        File.chmod(mode, @path)
      end

      private def place(bytes, folder)
        Dir.mkdir(folder)
        File.join(folder, File.basename(@path)).tap { |path| File.binwrite(path, bytes) }
      end
    end
  end
end
