# frozen_string_literal: true

require_relative "../error"

module Fledge
  module WindowsResources
    # The resources of a Windows program, each by its type, its ID, and
    # its language, which the program's resource section holds as a tree
    # of three levels of directories (Microsoft Learn, "PE Format", "The
    # .rsrc Section"). A resource with a name in place of a number, which
    # no launcher of Fledge's has, is refused, not dropped.
    class Tree # :nodoc:
      # The high bit of a directory entry's two words: the ID is a name's
      # offset, or the target is another directory's.
      HIGH = 0x8000_0000

      #--
      # SPDX-SnippetBegin
      # SPDX-License-Identifier: MIT
      # SPDX-SnippetCopyrightText: 2009-2020 Lars Christensen
      # SPDX-SnippetCopyrightText: 2020-2025 The OCRAN Committers Team
      # SPDX-SnippetComment: Ocran 1.5.1's lib/ocran/pe_resources.rb,
      #   PeResources#read_tree, #read_directory, #build_tree, and
      #   #sort_entries. The port keeps the leaves in one flat Hash, reads
      #   and writes numbered entries alone, refuses a named one and a tree
      #   of another depth, and writes the directories of each level
      #   together.
      #++

      # The tree in +section+, the bytes of a resource section and those
      # after it that its data may lie in, at the virtual address +rva+,
      # of the program a message calls +name+.
      def self.read(section, rva:, name:)
        new(walk(section, offset: 0, key: [], name:).to_h do |key, entry|
          address, size = section.unpack("VV", offset: entry) #: [Integer, Integer]
          data = section.byteslice(address - rva, size) if address >= rva
          raise Error, "#{name}'s resources point outside their section" unless data && data.bytesize == size

          [key, data]
        end)
      rescue ArgumentError
        raise Error, "#{name}'s resources end past their section"
      end

      # Each leaf under the directory at +offset+: its type, ID, and
      # language, and the offset of its data entry.
      private_class_method def self.walk(section, offset:, key:, name:) # :nodoc:
        named, numbered = section.unpack("vv", offset: offset + 12) #: [Integer?, Integer?]
        raise Error, "#{name}'s resources end inside a directory" unless numbered
        raise Error, "#{name} has a resource with a name, which Fledge can't rewrite" unless named == 0

        Array.new(numbered) do |index|
          id, target = section.unpack("VV", offset: offset + 16 + (index * 8)) #: [Integer, Integer?]
          raise Error, "#{name}'s resources end inside a directory" unless target
          raise Error, "#{name}'s resources aren't a tree of types, IDs, and languages" unless target.anybits?(HIGH) == key.size < 2

          path = [*key, id]
          next [[path, target]] if key.size == 2

          walk(section, offset: target & ~HIGH, key: path, name:)
        end.flatten(1)
      end

      # The tree of +leaves+, each resource's bytes by its type, ID, and
      # language.
      def initialize(leaves)
        @leaves = leaves
      end

      # Each resource's bytes, by its type, ID, and language.
      attr_reader :leaves

      # This tree with +added+ as all the resources of the types +added+
      # has, in place of the ones it had of them.
      def replace(added)
        types = added.keys.map(&:first)
        Tree.new(@leaves.reject { |(type, _, _), _| types.include?(type) }.merge(added))
      end

      # The bytes of the resource section that holds the tree, at the
      # virtual address +rva+: the directories, level by level, then each
      # resource's data entry, then the data, each on eight bytes. It holds
      # no time, so one tree gives the same bytes on every computer.
      def section(rva)
        sorted = @leaves.sort
        directories = (0..2).flat_map { |depth| sorted.map { |key, _| key.first(depth) }.uniq }
        children = directories.to_h { |directory| [directory, sorted.filter_map { |key, _| key.first(directory.size + 1) if key.first(directory.size) == directory }.uniq] }
        offsets = {} # : Hash[Array[Integer], Integer]
        used = directories.reduce(0) do |offset, directory|
          offsets[directory] = offset
          offset + 16 + (children.fetch(directory).size * 8)
        end
        sorted.each_with_index { |(key, _), index| offsets[key] = used + (index * 16) }
        tables = directories.map do |directory|
          entries = children.fetch(directory).map { |child| [child.last, offsets.fetch(child) | ((child.size < 3) ? HIGH : 0)] }
          [0, 0, 0, 0, 0, entries.size].pack("VVvvvv") + entries.map { |entry| entry.pack("VV") }.join
        end
        lay_out(tables.join, sorted, rva)
      end

      # +directories+, the data entries of +sorted+, and their data.
      private def lay_out(directories, sorted, rva) # :nodoc:
        at = directories.bytesize + (sorted.size * 16)
        data = "".b
        entries = sorted.map do |_, bytes|
          data << ("\0".b * (-(at + data.bytesize) % 8))
          entry = [rva + at + data.bytesize, bytes.bytesize, 0, 0].pack("VVVV")
          data << bytes
          entry
        end
        directories + entries.join + data
      end

      #--
      # SPDX-SnippetEnd
      #++
    end
  end
end
