# frozen_string_literal: true

# Writes the CRC-32 of "hello" that crc_by_name gets from the computer's
# library, and that library's name, to the path in its first argument, as
# windowed_app reports, since a windowed app on Windows has no console.
require "crc_by_name"

File.write(ARGV.fetch(0), "crc_by_name opened #{CrcByName.library}: crc32(\"hello\") is #{CrcByName.crc32('hello').to_s(16)}\n")
