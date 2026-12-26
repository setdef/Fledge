# frozen_string_literal: true

module Fledge
  class SignCommand
    # How sh, the shell of macOS and Linux, gets a signing command and a
    # file's path: the path as the script's first positional parameter,
    # which sh puts where "$1" is and never reads as shell words, so that
    # every byte a name can hold reaches the command as it is.
    class Sh # :nodoc:
      SHELL = "/bin/sh"

      # What stands for the file's path: %1, bare or in quotes of its own.
      PLACEHOLDER = /"%1"|'%1'|%1/

      # The spans of a command that decide how sh reads what is in them: an
      # escaped character, and a quoted string, ended or not.
      SPANS = /\\.|'[^']*'?|"(?:\\.|[^"\\])*"?/m

      def placeholder
        PLACEHOLDER
      end

      def spans
        SPANS
      end

      # What takes %1's place: the parameter that holds the path.
      def quoted(_path)
        '"$1"'
      end

      # sh gets every name as it is.
      def unfit(_path)
        nil
      end

      # The arguments that run +script+, the command with "$1" in it, on the
      # file at +path+; "sh" is the script's $0, which sh names in its
      # messages.
      def argv(script, path)
        [SHELL, "-c", script, "sh", path]
      end
    end
  end
end
