# frozen_string_literal: true

require_relative "../error"

module Fledge
  module WindowsResources
    # The icon resources of an +.ico+ file: each of its images, and the
    # group that lists them, which Explorer, the taskbar, and a shortcut
    # read to choose the image of the size they show.
    class Icon # :nodoc:
      # The resource types of an icon's image and of a group of them.
      IMAGE = 3
      GROUP = 14

      # The sizes of an +.ico+ file's header and of each entry after it.
      HEADER = 6
      ENTRY = 16

      # The icon in +bytes+, an +.ico+ file a message calls +name+.
      def initialize(bytes, name:)
        @bytes = bytes
        @name = name
      end

      #--
      # SPDX-SnippetBegin
      # SPDX-License-Identifier: MIT
      # SPDX-SnippetCopyrightText: 2009-2020 Lars Christensen
      # SPDX-SnippetCopyrightText: 2020-2025 The OCRAN Committers Team
      # SPDX-SnippetComment: Ocran 1.5.1's lib/ocran/pe_resources.rb,
      #   PeResources#set_icon. The port answers the resources rather than
      #   setting them, and raises Fledge::Error for a file that isn't an
      #   icon or is cut short.
      #++

      # The icon's resources in +language+, each by its type, ID, and
      # language: the images, numbered from 1, and the group numbered 1.
      # Raises Fledge::Error when the file isn't an icon, or an image of it
      # ends past the file's end.
      def resources(language)
        reserved, type, count = @bytes.unpack("vvv")
        refuse unless reserved == 0 && type == 1 && count.to_i > 0

        entries = Array.new(count.to_i) { |index| entry(HEADER + (index * ENTRY)) }
        images = entries.each_with_index.to_h { |(_, image), index| [[IMAGE, index + 1, language], image] }
        listed = entries.each_with_index.map { |(shape, image), index| [*shape, image.bytesize, index + 1].pack("CCCCvvVv") }
        images.merge([GROUP, 1, language] => [0, 1, count].pack("vvv") + listed.join)
      end

      #--
      # SPDX-SnippetEnd
      #++

      # The shape the entry at +offset+ gives its image (width, height,
      # colors, a reserved byte, planes, and bits), and the image.
      private def entry(offset)
        *shape, size, at = @bytes.byteslice(offset, ENTRY).to_s.unpack("CCCCvvVV") #: Array[Integer]
        refuse unless at
        image = @bytes.byteslice(at, size.to_i)
        refuse unless image && image.bytesize == size

        [shape, image]
      end

      private def refuse
        raise Error, "#{@name} isn't a whole .ico file. Write it again with the program that made it, or give fledge.kdl's icon another .ico."
      end
    end
  end
end
