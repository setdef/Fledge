# frozen_string_literal: true

require_relative "../error"

module Fledge
  module Rpm
    # A cpio archive in the "newc" format, as it is written: each header and
    # each file in it ends at a multiple of 4 bytes, and it knows how many
    # bytes it has.
    class Cpio # :nodoc:
      # The most bytes that rpm counts of an archive in 32 bits.
      LIMIT = (2 ** 32) - 1

      # The name of the entry that ends an archive.
      TRAILER = "TRAILER!!!"

      # How many bytes the archive has.
      attr_reader :size

      # An archive written into +io+.
      def initialize(io)
        @io = io
        @size = 0
      end

      # Adds an entry: its header, thirteen numbers of eight hexadecimal
      # digits and the name, and then +size+ bytes, which the block writes
      # into the IO it is given. +number+ is one that no other entry has.
      def add(name, mode: 0, number: 0, size: 0, time: 0)
        numbers = [number, mode, 0, 0, 1, time, size, 0, 0, 0, 0, name.bytesize + 1, 0]
        header = "070701#{numbers.map { |each| format('%08x', each) }.join}#{name}\0".b
        @io.write(header)
        align(header.bytesize)
        raise Error, "the app is too large for an .rpm, whose files are under 4 GiB together" if @size + size > LIMIT

        yield @io if block_given?
        align(size)
      end

      def close
        add(TRAILER)
      end

      # Counts the +written+ bytes, and the zeros it writes after them.
      private def align(written)
        zeros = -written % 4
        @io.write("\0" * zeros)
        @size += written + zeros
      end
    end
  end
end
