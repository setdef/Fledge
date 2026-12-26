# frozen_string_literal: true

module Fledge
  class Nsis
    # Text inside an NSIS script, written as NSIS reads a string.
    module Quoting # :nodoc:
      # +text+ inside an NSIS string in double quotes: a dollar sign
      # doubled, so NSIS reads no variable in it, and a double quote as
      # <tt>$\"</tt> (NSIS's "Script File Format").
      private def nsis(text)
        text.gsub("$", "$$").gsub('"', '$\\"')
      end

      private def quote(text)
        "\"#{nsis(text)}\""
      end

      # The path +path+ of a file on the computer that builds, which
      # makensis opens as it compiles, in double quotes. It expands no
      # variable there, so a dollar sign stands for itself, and two would be
      # two.
      private def host_file(path)
        "\"#{Nsis.host_path(path).gsub('"', '$\\"')}\""
      end
    end
  end
end
