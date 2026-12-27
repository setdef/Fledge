# frozen_string_literal: true

module Fledge
  class Packages
    # The shell script a wheel installs as a command on macOS and Linux,
    # which becomes one program of the app, so that the words, the exit
    # status, signals, and the terminal are the app's. pip installs it in
    # the +bin+ folder of an environment whose +lib+ folder holds the app,
    # and pipx and uv link to it from a folder on +PATH+, so the script
    # follows its links to find the app. A script that can't start the app
    # exits with 127 when the app isn't there, and else with 126, as env
    # does (POSIX).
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
            [ -e "$program" ] && break
            [ -h "$self" ] || break
            link=$(readlink "$self")
            case $link in /*) self=$link ;; *) self=${self%/*}/$link ;; esac
          done
          stop() {
            trap - EXIT
            echo "${0##*/}: $2: $program. Install it again." >&2
            exit "$1"
          }
          [ -e "$program" ] || stop 127 "the app isn't there"
          { [ -f "$program" ] && [ -x "$program" ] && [ -s "$program" ]; } || stop 126 "can't start the app"
          # A shell that can't exec the program exits, and runs the trap, or, as
          # bash does with execfail, goes on to the last line.
          trap 'stop 126 "can'\\''t start the app"' EXIT
          [ -z "$BASH_VERSION" ] || shopt -s execfail
          exec "$program" "$@"
          stop 126 "can't start the app"
        SH
      end

      private def quoted
        "'#{@name.gsub("'") { "'\\''" }}'"
      end
    end
  end
end
