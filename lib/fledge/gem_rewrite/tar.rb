# frozen_string_literal: true

require "rubygems"
require "rubygems/package"
require "stringio"
require_relative "../archive/ustar_name"
require_relative "../error"

module Fledge
  class GemRewrite
    # It copies each header's bytes, since RubyGems' TarWriter writes one with
    # another time and owner than the author's.
    class Tar # :nodoc:
      BLOCK = 512

      # Where a header has its file's size and time, and its own checksum
      # (POSIX.1-2024, pax, "ustar Interchange Format").
      SIZE = (124...136)
      TIME = (136...148)
      CHECKSUM = (148...156)

      class Member < Data.define(:name, :file, :header, :content) # :nodoc:
        def to_s
          "#{header}#{content}#{"\0" * (-content.bytesize % BLOCK)}".b
        end

        def holding(other)
          header = self.header.dup
          header[SIZE] = format("%011o\0", other.bytesize)
          header[CHECKSUM] = " " * CHECKSUM.size.to_i
          header[CHECKSUM] = format("%06o\0 ", header.sum(0))
          Member.new(name:, file:, header:, content: other.b)
        end
      end

      def initialize(bytes)
        @bytes = bytes
      end

      def files
        members.select(&:file).to_h { |member| [member.name, member.content] }
      end

      def with(changed, added: {}, without: [])
        kept = members.reject { |member| without.include?(member.name) }
        written = kept.map { |member| (member.file && changed.key?(member.name)) ? member.holding(changed.fetch(member.name)) : member }
        [*written, *added.map { |path, content| member(path, content) }, ending].join
      end

      # The empty blocks that end a tar.
      private def ending
        @bytes.byteslice(members.sum { |member| member.to_s.bytesize }, @bytes.bytesize).to_s
      end

      # A name as GemPackage has it, since an author's tar may begin each with
      # "./".
      private def members
        @members ||= begin
          io = StringIO.new(@bytes)
          Gem::Package::TarReader.new(io).map do |entry|
            header = @bytes.byteslice(io.pos - BLOCK, BLOCK).to_s
            Member.new(name: entry.full_name.delete_prefix("./"), file: entry.file?, header:, content: entry.read.to_s.b)
          end
        end
      end

      private def member(path, content)
        name, prefix = Archive::UstarName.split(path) || raise(Error, "#{path} is too long a path for a .gem file")
        header = Gem::Package::TarHeader.new(name:, prefix:, mode: 0o644, size: content.bytesize, mtime: @bytes.byteslice(TIME).to_s.oct)
        Member.new(name: path, file: true, header: header.to_s, content: content.b)
      end
    end
  end
end
