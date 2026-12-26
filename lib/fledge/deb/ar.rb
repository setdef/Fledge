# frozen_string_literal: true

require_relative "../repeatable_tar_gz"

module Fledge
  module Deb
    # The ar archive a .deb is (deb(5)), in the common format, with each
    # member's time fixed and root's numbers for its owner.
    module Ar # :nodoc:
      # Writes to +path+ the members of +files+, each a name of at most 16
      # bytes and the file whose bytes it holds, in their order.
      def self.write(path, files)
        File.open(path, "wb") do |io|
          io.write("!<arch>\n")
          files.each do |name, source|
            size = File.size(source)
            io.write(format("%-16s%-12d%-6d%-6d%-8s%-10d`\n", name, RepeatableTarGz::TIME, 0, 0, "100644", size))
            IO.copy_stream(source, io)
            io.write("\n") if size.odd?
          end
        end
      end
    end
  end
end
