# frozen_string_literal: true

require "digest"
require "zlib"

# Reads an .rpm back as rpm's docs/manual/format_v4.md and
# format_header.md describe the format, with no tool of rpm's, so that the
# tests read one on every system.
module RpmReading
  MAGIC = "\x8E\xAD\xE8\x01\0\0\0\0".b

  # The tags the tests ask for, by rpm's names (include/rpm/rpmtag.h).
  TAGS = {
    NAME: 1000,
    VERSION: 1001,
    RELEASE: 1002,
    SUMMARY: 1004,
    DESCRIPTION: 1005,
    BUILDTIME: 1006,
    SIZE: 1009,
    VENDOR: 1011,
    LICENSE: 1014,
    URL: 1020,
    OS: 1021,
    ARCH: 1022,
    PREIN: 1023,
    FILESIZES: 1028,
    FILEMODES: 1030,
    FILEMTIMES: 1034,
    FILEDIGESTS: 1035,
    FILELINKTOS: 1036,
    FILEFLAGS: 1037,
    FILEUSERNAME: 1039,
    FILEGROUPNAME: 1040,
    SOURCERPM: 1044,
    PROVIDENAME: 1047,
    REQUIREFLAGS: 1048,
    REQUIRENAME: 1049,
    REQUIREVERSION: 1050,
    PREINPROG: 1085,
    FILEINODES: 1096,
    PROVIDEVERSION: 1113,
    DIRINDEXES: 1116,
    BASENAMES: 1117,
    DIRNAMES: 1118,
    PAYLOADCOMPRESSOR: 1125,
    PAYLOADSHA256: 5092,
  }.freeze

  # One file of an .rpm: what the header and the archive both say of it,
  # and its bytes.
  Installed = Data.define(:path, :mode, :link, :content, :time, :license)

  # The parts of the .rpm at +path+: the lead, the two headers, each as its
  # values by tag, and the payload, still compressed.
  Parts = Data.define(:lead, :signature, :header, :header_bytes, :payload)

  def parts(path)
    bytes = File.binread(path)
    signature, at = header_at(bytes, 96, 62)
    start = at + (-at % 8)
    header, at = header_at(bytes, start, 63)
    Parts.new(lead: bytes.byteslice(0, 96), signature:, header:, header_bytes: bytes.byteslice(start, at - start), payload: bytes.byteslice(at..))
  end

  # The value of the tag that rpm calls +name+ in the .rpm at +path+, or
  # +nil+: a string, or an array.
  def tag(path, name)
    parts(path).header[TAGS.fetch(name)]
  end

  # What the .rpm at +path+ requires, as rpm --requires prints it.
  def requires(path)
    header = parts(path).header
    names, flags, versions = header.values_at(*TAGS.values_at(:REQUIRENAME, :REQUIREFLAGS, :REQUIREVERSION))
    comparisons = { 2 => "<", 4 => ">", 8 => "=", 10 => "<=", 12 => ">=" }
    names.zip(flags, versions).map { |name, flag, version| [name, comparisons[flag & 15], version].compact.reject(&:empty?).join(" ") }
  end

  # The files, folders, and links that the .rpm at +path+ installs, in its
  # order, having held its header to its archive.
  def installed_files(path)
    parts = parts(path)
    values = -> (name) { parts.header.fetch(TAGS.fetch(name)) }
    paths = values.(:DIRINDEXES).zip(values.(:BASENAMES)).map { |folder, name| utf8(values.(:DIRNAMES).fetch(folder) + name) }
    archive = cpio(Zlib.gunzip(parts.payload))
    assert_equal paths, archive.map { |entry| entry.fetch(:name).delete_prefix(".") }
    assert_equal values.(:FILEMODES), archive.map { |entry| entry.fetch(:mode) }

    paths.each_with_index.map do |file, at|
      mode, content = archive.fetch(at).values_at(:mode, :content)
      link = values.(:FILELINKTOS).fetch(at)
      assert_equal content.bytesize, values.(:FILESIZES).fetch(at), file
      assert_equal((mode >> 12 == 8) ? Digest::SHA256.hexdigest(content) : "", values.(:FILEDIGESTS).fetch(at), file)
      assert_equal content, link, file if mode >> 12 == 10
      Installed.new(path: file, mode:, link: utf8(link), content:, time: values.(:FILEMTIMES).fetch(at), license: values.(:FILEFLAGS).fetch(at) == 128)
    end
  end

  def installed_file(path, file)
    files = installed_files(path)
    files.find { |each| each.path == file } or flunk "the .rpm has no #{file}: #{files.map(&:path).join(' ')}"
  end

  # The values of the header at +at+ in +bytes+, by tag, whose trailer has
  # the tag +region+, and where it ends.
  private def header_at(bytes, at, region)
    assert_equal MAGIC, bytes.byteslice(at, 8)
    count, length = bytes.byteslice(at + 8, 8).unpack("N2")
    index = Array.new(count) { |entry| bytes.byteslice(at + 16 + (entry * 16), 16).unpack("NNl>N") }
    data = bytes.byteslice(at + 16 + (count * 16), length)
    first = index.shift
    assert_equal [region, 7, length - 16, 16], first
    assert_equal [region, 7, -16 * count, 16], data.byteslice(-16, 16).unpack("NNl>N")
    assert_equal index.map(&:first).uniq.sort, index.map(&:first)
    [index.to_h { |tag, type, offset, values| [tag, value(data, type, offset, values)] }, at + 16 + (count * 16) + length]
  end

  private def value(data, type, offset, count)
    case type
    when 3 then data.byteslice(offset, count * 2).unpack("n*").tap { assert_equal 0, offset % 2 }
    when 4 then data.byteslice(offset, count * 4).unpack("N*").tap { assert_equal 0, offset % 4 }
    when 7 then data.byteslice(offset, count)
    when 6, 9 then utf8(data.byteslice(offset..).unpack1("Z*"))
    when 8 then data.byteslice(offset..).split("\0", count + 1).first(count)
    else flunk "no test reads type #{type}"
    end
  end

  # The entries of the cpio archive +bytes+ in the newc format, but its
  # trailer.
  private def cpio(bytes)
    entries = []
    at = 0
    loop do
      assert_equal "070701", bytes.byteslice(at, 6)
      numbers = bytes.byteslice(at + 6, 104).scan(/.{8}/).map { |digits| digits.to_i(16) }
      size, length = numbers.values_at(6, 11)
      name = utf8(bytes.byteslice(at + 110, length - 1))
      at += 110 + length
      at += -at % 4
      return entries if name == "TRAILER!!!"

      entries << { name:, mode: numbers.fetch(1), content: bytes.byteslice(at, size) }
      at += size
      at += -at % 4
    end
  end

  private def utf8(bytes)
    bytes.dup.force_encoding(Encoding::UTF_8)
  end
end
