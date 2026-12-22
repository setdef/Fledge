# frozen_string_literal: true

module Fledge
  class Packages
    # The shell script a wheel installs as a command on macOS and Linux,
    # which becomes one program of the app, so that the words, the exit
    # status, signals, and the terminal are the app's. pip installs it in
    # the +bin+ folder of an environment whose +lib+ folder holds the app,
    # and pipx and uv link to it from a folder on +PATH+, so the script
    # follows its links to find the app.
    class ShellStarter
      # The script that starts the program +name+, the file at +name+ in the
      # app folder, which is +app+ in the environment's lib folder.
      def initialize(app, name)
        @app = app
        @name = name
      end

      # The script's text.
      def source
        <<~SH
          #!/bin/sh
          # Written by fledge build: starts the app with the words it was given.
          self=$0
          case $self in */*) ;; *) self=./$self ;; esac
          while :; do
            program=${self%/*}/../lib/#{@app}/#{quoted}
            [ -f "$program" ] && exec "$program" "$@"
            [ -h "$self" ] || break
            link=$(readlink "$self")
            case $link in /*) self=$link ;; *) self=${self%/*}/$link ;; esac
          done
          echo "$0: can't find the app this command starts. Install it again." >&2
          exit 127
        SH
      end

      private def quoted
        "'#{@name.gsub("'") { "'\\''" }}'"
      end
    end
  end
end
