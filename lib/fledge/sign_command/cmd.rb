# frozen_string_literal: true

module Fledge
  class SignCommand
    # How Windows' cmd.exe reads a signing command, and so how a file's
    # path reaches it: between double quotes, which keep <tt>&</tt>,
    # <tt>^</tt>, and spaces as they are, but not <tt>%</tt>, which cmd.exe
    # expands inside quotes too.
    class Cmd # :nodoc:
      # The text before the command that has cmd.exe run it, as makensis
      # runs a !finalize command (its sane_system, in NSIS's
      # Source/util.cpp): Ruby gives cmd.exe a command line that begins with
      # an internal command (win32/win32.c, is_internal_cmd), and "IF 1==1"
      # keeps cmd.exe from taking the quotes off a command that begins with
      # one.
      PREFIX = "IF 1==1 "

      # What stands for the file's path: %1, bare or in double quotes of
      # its own.
      PLACEHOLDER = /"%1"|%1/

      # The spans of a command that hide what is in them from cmd.exe, or
      # from the reader of them: a caret and what it escapes, and a quoted
      # string, ended or not.
      SPANS = /\^.|"[^"]*"?/m

      def placeholder
        PLACEHOLDER
      end

      def spans
        SPANS
      end

      # What takes %1's place for the file at +path+.
      def quoted(path)
        "\"#{path}\""
      end

      # Why cmd.exe would not give the command the name in +path+ as it is,
      # or +nil+.
      def unfit(path)
        return "cmd.exe would expand the % in its name" if path.include?("%")

        "its name holds a quote or a line break" if path.match?(/["\r\n]/)
      end

      # The arguments that run +script+, the command with the file's path in
      # it.
      def argv(script, _path)
        ["#{PREFIX}#{script}"]
      end
    end
  end
end
