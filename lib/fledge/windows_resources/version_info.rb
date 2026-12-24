# frozen_string_literal: true

module Fledge
  module WindowsResources
    # A program's version information, the VS_VERSIONINFO resource that
    # Explorer's Properties dialog and Task Manager read: the file and
    # product versions as four numbers, and the strings, in US English.
    class VersionInfo # :nodoc:
      # The resource's type.
      TYPE = 16

      # US English, and the code page of its strings, UTF-16.
      LANGUAGE = 0x409
      CODE_PAGE = 0x4b0

      # A VS_FIXEDFILEINFO's signature and structure version, and what its
      # file is: of 32-bit or 64-bit Windows, and an application.
      SIGNATURE = 0xFEEF_04BD
      STRUCTURE = 0x1_0000
      FLAGS_MASK = 0x3F
      WINDOWS32 = 0x4
      APPLICATION = 0x1

      # The version information with +numbers+, the four of both versions,
      # and +strings+, each by its name.
      def initialize(numbers:, strings:)
        @numbers = numbers
        @strings = strings
      end

      #--
      # SPDX-SnippetBegin
      # SPDX-License-Identifier: MIT
      # SPDX-SnippetCopyrightText: 2009-2020 Lars Christensen
      # SPDX-SnippetCopyrightText: 2020-2025 The OCRAN Committers Team
      # SPDX-SnippetComment: Ocran 1.5.1's lib/ocran/ed_resource_builder.rb,
      #   EdResource::Build.wsz, .node, .fixed_file_info, .string_node, and
      #   .version_info. The port takes the four numbers parsed already, the
      #   same for the file and the product.
      #++

      # The resource, by its type, ID, and language.
      def resources
        { [TYPE, 1, LANGUAGE] => to_binary }
      end

      # The resource's bytes.
      def to_binary
        table = node("040904B0", children: @strings.map { |name, text| node(name, value: wide(text), length: wide(text).bytesize / 2) })
        translation = node("Translation", text: false, value: [LANGUAGE, CODE_PAGE].pack("vv"), length: 4)
        node("VS_VERSION_INFO", text: false, value: fixed, length: fixed.bytesize,
          children: [node("StringFileInfo", children: [table]), node("VarFileInfo", children: [translation])])
      end

      # One node: its length, its value's length (in bytes, or in UTF-16
      # words for a string), whether its value is text, its name, its value,
      # and its children, the value and each child on four bytes from the
      # node's start.
      private def node(name, value: "".b, length: 0, text: true, children: [])
        body = wide(name)
        [value, *children].each do |part|
          # Every part is an even number of bytes, so after the header's
          # six, two more reach the next four.
          body << "\0\0".b if body.bytesize % 4 == 0
          body << part
        end
        [6 + body.bytesize, length, text ? 1 : 0].pack("vvv") + body
      end

      private def fixed
        major, minor, patch, revision = @numbers
        version = [(major.to_i << 16) | minor.to_i, (patch.to_i << 16) | revision.to_i]
        [SIGNATURE, STRUCTURE, *version, *version, FLAGS_MASK, 0, WINDOWS32, APPLICATION, 0, 0, 0].pack("V13")
      end

      # +text+ in UTF-16, ended by a zero.
      private def wide(text)
        "#{text}\0".encode(Encoding::UTF_16LE).b
      end

      #--
      # SPDX-SnippetEnd
      #++
    end
  end
end
