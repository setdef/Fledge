# frozen_string_literal: true

# A 64-bit Windows program with the parts Fledge::WindowsResources reads
# and writes, for the tests: its headers, a section of code, and a section
# of resources that holds a manifest, as Fledge's launchers have. Windows
# can't run it; the tests that need a program it runs use a runtime's.
module WindowsProgram
  CONSOLE = 3
  GUI = 2
  MANIFEST = [24, 1, 0x409].freeze

  # The offsets of its headers, and of each section's data in the file.
  PE = 0x80
  OPTIONAL = PE + 24
  TABLE = OPTIONAL + 240
  HEADERS = 0x400
  CODE = 0x200

  # The program, a +subsystem+ one, with +resources+ (each by its type,
  # ID, and language), which start +at+ bytes into their section.
  def self.bytes(subsystem: CONSOLE, resources: { MANIFEST => "<assembly/>" }, at: 0)
    tree = Fledge::WindowsResources::Tree.new(resources).section(0x2000 + at)
    data = ("\0".b * at) + tree
    size = (data.bytesize + 0x1ff) / 0x200 * 0x200
    out = "\0".b * HEADERS
    out[0, 2] = "MZ".b
    out[0x3c, 4] = [PE].pack("V")
    out[PE, 24] = ["PE".b, 0x8664, 2, 0, 0, 0, 240, 0x22].pack("a4vvVVVvv")
    out[OPTIONAL, 2] = [0x20b].pack("v")
    out[OPTIONAL + 32, 8] = [0x1000, 0x200].pack("VV")
    out[OPTIONAL + 56, 12] = [0x3000, HEADERS, 1234].pack("VVV")
    out[OPTIONAL + 68, 2] = [subsystem].pack("v")
    out[OPTIONAL + 108, 4] = [16].pack("V")
    out[OPTIONAL + 128, 8] = [0x2000 + at, tree.bytesize].pack("VV")
    out[TABLE, 40] = [".text".b, CODE, 0x1000, CODE, HEADERS].pack("a8VVVV").ljust(40, "\0".b)
    out[TABLE + 40, 40] = [".rsrc".b, data.bytesize, 0x2000, size, HEADERS + CODE].pack("a8VVVV").ljust(40, "\0".b)
    out + ("\xC3".b * CODE) + data.ljust(size, "\0".b)
  end
end
