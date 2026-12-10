# frozen_string_literal: true

require "fiddle"

# A CRC-32 from a library the computer provides, which Fiddle opens by
# the name the computer's system gives it and no compiled file lists, as
# a gem such as ruby-vips opens its library.
module CrcByName
  # Each system's library, and its function that computes a CRC-32: zlib's
  # on Linux and macOS, and ntdll's on Windows, which every Windows has.
  # zlib's first argument is a long and ntdll's a 32-bit integer; the
  # initial value 0 is the same in both.
  LIBRARIES = {
    "linux" => ["libz.so.1", "crc32"],
    "darwin" => ["libz.1.dylib", "crc32"],
    "mingw" => ["ntdll.dll", "RtlComputeCrc32"],
  }.freeze

  # The name of the library this computer's system provides.
  def self.library = LIBRARIES.fetch(host).first

  # The CRC-32 of +string+, as the computer's library computes it.
  def self.crc32(string)
    name, function = LIBRARIES.fetch(host)
    crc32 = Fiddle::Function.new(Fiddle.dlopen(name)[function], [Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT], Fiddle::TYPE_INT)
    crc32.call(0, string, string.bytesize) & 0xFFFFFFFF
  end

  def self.host = RbConfig::CONFIG.fetch("host_os")[/linux|darwin|mingw/]
  private_class_method :host
end
