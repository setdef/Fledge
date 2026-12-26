# frozen_string_literal: true

require "digest"
require "stringio"
require "zlib"
require_relative "../error"
require_relative "../repeatable_tar_gz"
require_relative "zip_records"

module Fledge
  class Msix
    # Fledge's own writer of an MSIX package: a ZIP of the app's files, each
    # named as an Open Packaging Conventions part, with
    # <tt>AppxBlockMap.xml</tt>, which holds a SHA-256 of each 64 KiB of
    # each file, and <tt>[Content_Types].xml</tt>. Signing adds the
    # signature.
    class Package # :nodoc:
      # The bytes of a file that one hash of the block map covers.
      BLOCK = 65_536

      MANIFEST = "AppxManifest.xml"
      BLOCK_MAP = "AppxBlockMap.xml"
      CONTENT_TYPES = "[Content_Types].xml"

      # The bytes of a file's name, as binary, that a part's name writes as
      # %XX: these of ASCII, and each byte of a letter outside it.
      ENCODED = Regexp.new("[ !\\#$%&'()+,;=@\\[\\]{}^`\\x80-\\xFF]", Regexp::NOENCODING)

      TYPES = {
        "/#{MANIFEST}" => "application/vnd.ms-appx.manifest+xml",
        "/#{BLOCK_MAP}" => "application/vnd.ms-appx.blockmap+xml",
      }.freeze

      # +name+, a path with slashes, as the package's ZIP and content types
      # spell it.
      def self.part_name(name)
        name.b.gsub(ENCODED) { |byte| format("%%%02X", byte.ord) }.force_encoding(Encoding::UTF_8)
      end

      # A writer that dates the package's entries +time+, in seconds since
      # 1970.
      def initialize(time: RepeatableTarGz::TIME)
        @time = time
      end

      # Writes to +to+ the package that holds +files+, the file on this
      # computer of each path in the package, the manifest's among them.
      # +work+ is unused; MakeAppx needs a folder. Raises Fledge::Error when
      # two paths differ only in case.
      def pack(files, to:, work: nil)
        check_names(files.keys)
        File.open(to, "wb") do |io|
          zip = ZipRecords.new(io, time: @time)
          names = files.keys.sort_by { |name| [(name == MANIFEST) ? 1 : 0, name] }
          blocks = names.map { |name| add(zip, name, files.fetch(name)) }
          add_text(zip, BLOCK_MAP, block_map(blocks))
          add_text(zip, CONTENT_TYPES, content_types(names))
          zip.close
        end
      end

      private def check_names(names)
        twins = names.group_by(&:downcase).values.find { |same| same.size > 1 } or return

        raise Error, "#{twins.join(' and ')} differ only in case, and Windows keeps one of them. Rename one."
      end

      # Writes the file at +source+ as +name+, and returns its File element
      # of the block map.
      private def add(zip, name, source)
        File.open(source, "rb") do |file|
          entry(zip, name, self.class.part_name(name), file, file.size)
        end
      end

      private def add_text(zip, name, text)
        bytes = text.b
        entry(zip, name, name, StringIO.new(bytes), bytes.bytesize)
      end

      # Each block is compressed up to a full flush, so that Windows can
      # expand any one of them without those before it. The end of the
      # stream that follows the last is in no block's size.
      private def entry(zip, name, part, io, size)
        blocks = [] # : Array[String]
        compressed = !size.zero?
        header = zip.add(part, compressed ? ZipRecords::DEFLATED : ZipRecords::STORED) do |write|
          crc = 0
          deflate = Zlib::Deflate.new(Zlib::DEFAULT_COMPRESSION, -Zlib::MAX_WBITS)
          while (block = io.read(BLOCK))
            crc = Zlib.crc32(block, crc)
            bytes = deflate.deflate(block, Zlib::FULL_FLUSH)
            write.call(bytes)
            blocks << %(<Block Hash="#{[Digest::SHA256.digest(block)].pack('m0')}" Size="#{bytes.bytesize}"/>)
          end
          write.call(deflate.finish) if compressed
          deflate.close
          [crc, size]
        end
        %(<File Name="#{xml(name.tr('/', '\\'))}" Size="#{size}" LfhSize="#{header}">#{blocks.join}</File>)
      end

      private def block_map(files)
        %(<?xml version="1.0" encoding="UTF-8" standalone="no"?>\r\n) +
          %(<BlockMap xmlns="http://schemas.microsoft.com/appx/2010/blockmap" HashMethod="http://www.w3.org/2001/04/xmlenc#sha256">) +
          "#{files.join}</BlockMap>"
      end

      # A type for each extension, whatever its capitals, and for each part
      # with none or with a type of its own.
      private def content_types(names)
        parts = (names + [BLOCK_MAP]).map { |name| "/#{self.class.part_name(name)}" }
        defaults = parts.reject { |part| TYPES.key?(part) }.filter_map { |part| File.extname(part).delete_prefix(".").downcase unless File.extname(part).empty? }.uniq
        overrides = parts.select { |part| TYPES.key?(part) || File.extname(part).empty? }
        [
          %(<?xml version="1.0" encoding="UTF-8"?>\r\n<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">),
          *defaults.map { |extension| %(<Default Extension="#{xml(extension)}" ContentType="#{(extension == 'png') ? 'image/png' : 'application/octet-stream'}"/>) },
          *overrides.map { |part| %(<Override PartName="#{xml(part)}" ContentType="#{TYPES.fetch(part, 'application/octet-stream')}"/>) },
          "</Types>",
        ].join
      end

      private def xml(text)
        text.gsub(/[&<>"']/, "&" => "&amp;", "<" => "&lt;", ">" => "&gt;", '"' => "&quot;", "'" => "&apos;")
      end
    end
  end
end
