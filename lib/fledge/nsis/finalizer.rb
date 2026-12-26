# frozen_string_literal: true

module Fledge
  class Nsis
    # How a setup program, and the uninstaller in it, are signed. makensis
    # packs the uninstaller into the setup program as it writes it, so only a
    # command that makensis runs can sign it. This has makensis run the
    # signer's command on both, as Windows' cmd.exe reads it, or on neither
    # when there is no signer.
    class Finalizer # :nodoc:
      def initialize(signing)
        @signing = signing
      end

      # The command makensis runs on the uninstaller, with %1 for its path,
      # or +nil+.
      def uninstaller
        @signing&.command_line
      end

      # The command makensis runs on the setup program, or +nil+.
      def setup
        @signing&.command_line
      end

      # The variables that the commands read.
      def environment
        {}
      end

      # Signs the setup program at +path+, once makensis has written it, if
      # makensis did not.
      def finish(path); end

      # The exit status of a command, from what makensis says it returned.
      def exit_status(returned)
        returned
      end

      # +output+, what makensis printed, as a person may see it.
      def said(output)
        output
      end

      # The one for a command that sh runs. makensis writes a file's path
      # into the command, where sh reads a quote or a dollar sign in it. The
      # uninstaller's is a temporary file of makensis' own, with neither, but
      # the setup program's has the app's name and the folder it is built in.
      # So makensis has only the uninstaller signed, and the signer itself
      # gives sh the setup program's path. The command is in a file, which
      # sh finds by a variable, so that makensis reads none of it either.
      class Sh < Finalizer # :nodoc:
        VARIABLE = "FLEDGE_SIGN_SCRIPT"

        # +signing+ is a Fledge::SignCommand, whose command goes in the
        # folder +work+, for +shell+, sh's path, to run.
        def initialize(signing, work, shell:)
          super(signing)
          @command = signing
          @shell = shell
          @script = signing.script("")
          @path = File.join(work, "sign.sh")
          File.write(@path, @script)
        end

        def uninstaller
          "#{@shell} \"$#{VARIABLE}\" \"%1\""
        end

        def setup
          nil
        end

        def environment
          { VARIABLE => @path }
        end

        def finish(path)
          @command.sign(path)
        end

        # On macOS and Linux makensis says what wait(2) gave, which has the
        # exit status above its low byte.
        def exit_status(returned)
          returned >> 8
        end

        def said(output)
          @command.said(output, @script)
        end
      end
    end
  end
end
