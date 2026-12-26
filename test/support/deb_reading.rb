# frozen_string_literal: true

require "rubygems/package"
require "stringio"
require "zlib"

# Reads a .deb back as deb(5) describes the format, with no tool of
# Debian's, so that the tests read one on every system.
module DebReading
  # One entry of a .deb's tar: its name, its type as tar flags it, its
  # mode, its owner, where a link leads, and a file's bytes.
  Packed = Data.define(:name, :type, :mode, :owner, :link, :content, :time)

  # The members of the ar archive at +path+, by name.
  def ar(path)
    bytes = File.binread(path)
    assert_equal "!<arch>\n", bytes.byteslice(0, 8)
    members = {}
    at = 8
    while at < bytes.bytesize
      header = bytes.byteslice(at, 60)
      size = header.byteslice(48, 10).to_i
      members[header.byteslice(0, 16).rstrip] = bytes.byteslice(at + 60, size)
      at += 60 + size + (size % 2)
    end
    members
  end

  # The entries of the tar +member+ of the .deb at +deb+, in their order,
  # with GNU's long names and link targets in place.
  def entries(deb, member = "data.tar.gz")
    tar = Zlib.gunzip(ar(deb).fetch(member))
    long = {}
    Gem::Package::TarReader.new(StringIO.new(tar)).filter_map do |entry|
      header = entry.header
      if %w[L K].include?(header.typeflag)
        long[header.typeflag] = entry.read.delete_suffix("\0")
        next
      end

      name = long.delete("L") || [header.prefix, header.name].reject(&:empty?).join("/")
      Packed.new(name: name.dup.force_encoding(Encoding::UTF_8), type: header.typeflag, mode: header.mode, owner: "#{header.uname}/#{header.gname}",
        link: (long.delete("K") || header.linkname).dup.force_encoding(Encoding::UTF_8), content: entry.read.to_s, time: header.mtime)
    end
  end

  # The names of what the .deb at +deb+ installs.
  def names(deb)
    entries(deb).map(&:name)
  end

  # The entry the .deb at +deb+ installs as +name+.
  def installed(deb, name)
    entries(deb).find { |entry| entry.name == name } or flunk "the .deb has no #{name}: #{names(deb).join(' ')}"
  end

  # The field +name+ of the control file of the .deb at +deb+, with its
  # continuation lines, or "" when it has none.
  def field(deb, name)
    control = entries(deb, "control.tar.gz").find { |entry| entry.name == "./control" }.content.dup.force_encoding(Encoding::UTF_8)
    control[/^#{name}: (.*(?:\n .*)*)/, 1].to_s
  end
end
