# frozen_string_literal: true

module Fledge
  class Msix
    # The records of the ZIP that an MSIX package is, with each file's
    # sizes and checksum after its bytes, and the ZIP64 forms at the end
    # whatever the package's size, as MakeAppx writes them. rubyzip, which
    # writes Fledge's other ZIPs, has no way to take bytes compressed
    # already, which a package's block map needs (Msix::Package).
    class ZipRecords # :nodoc:
      STORED = 0
      DEFLATED = 8

      # ZIP 4.5, the first with ZIP64.
      VERSION = 45

      # General purpose bit 3: sizes and checksum follow the data.
      FLAGS = 0x0008

      # What a 32-bit field holds when ZIP64 holds its value.
      ELSEWHERE = 0xFFFFFFFF

      # Writes to +io+, dating every entry +time+, in seconds since 1970.
      def initialize(io, time:)
        @io = io
        utc = Time.at(time).utc
        @date = ((utc.year.clamp(1980, 2107) - 1980) << 9) | (utc.month << 5) | utc.day
        @time = (utc.hour << 11) | (utc.min << 5) | (utc.sec / 2)
        @directory = +"".b
        @count = 0
        @offset = 0
      end

      # Writes an entry named +name+, compressed by +method+, whose bytes the
      # block writes, as they go into the ZIP, to the Proc it is given. The
      # block returns the CRC-32 and the size of the bytes before they were
      # compressed. Returns the size of the entry's local header.
      def add(name, method)
        name = name.b
        start = @offset
        write([0x04034b50, VERSION, FLAGS, method, @time, @date, 0, 0, 0, name.bytesize, 0].pack("Vv5V3v2") + name)
        header = @offset - start
        compressed = 0
        crc, size = yield(-> (bytes) { compressed += write(bytes) })
        write([0x08074b50, crc, compressed, size].pack("V2Q<2"))
        record(name, method, crc, compressed, size, start)
        header
      end

      # Writes the central directory and its end.
      def close
        start = @offset
        write(@directory)
        length = @offset - start
        zip64 = @offset
        write([0x06064b50, 44, VERSION, VERSION, 0, 0, @count, @count, length, start].pack("VQ<v2V2Q<4"))
        write([0x07064b50, 0, zip64, 1].pack("V2Q<V"))
        write([0x06054b50, 0, 0, 0xFFFF, 0xFFFF, ELSEWHERE, ELSEWHERE, 0].pack("Vv4V2v"))
      end

      private def record(name, method, crc, compressed, size, start)
        extra = [1, 24, size, compressed, start].pack("v2Q<3")
        @directory << [
          0x02014b50,
          VERSION,
          VERSION,
          FLAGS,
          method,
          @time,
          @date,
          crc,
          ELSEWHERE,
          ELSEWHERE,
          name.bytesize,
          extra.bytesize,
          0,
          0,
          0,
          0,
          ELSEWHERE,
].pack("Vv6V3v5V2") << name << extra
        @count += 1
      end

      private def write(bytes)
        written = @io.write(bytes)
        @offset += written
        written
      end
    end
  end
end
