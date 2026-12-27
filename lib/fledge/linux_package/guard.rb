# frozen_string_literal: true

module Fledge
  module LinuxPackage
    # The script of a console app's package that the package manager runs
    # before it unpacks the package, and which refuses to install it where it
    # would take the place of something else. A package manager by itself
    # refuses only a file that another package lists, and takes a package of
    # the same name for an older or newer one of the app's.
    #
    # +package+ and each of +commands+ are words a shell reads as
    # themselves (Shell, Packages::Command::WORD). What differs by package
    # manager is +replacing+, the condition by which the script knows that a
    # package of its name is installed, +remove+, the command that removes
    # one, and +root+, the variable that holds the folder of the system it
    # installs into, or nothing.
    class Guard < Data.define(:package, :commands, :replacing, :remove, :root) # :nodoc:
      # The folders that distributions put commands in, and that the app's
      # link would come before or replace. The administrator's /usr/local
      # comes before the app's /usr/bin.
      FOLDERS = %w[/usr/bin /usr/sbin /usr/games /bin /sbin].freeze

      # What runs the script.
      SHELL = "/bin/sh"

      def initialize(root: "", **)
        super
      end

      def to_s
        <<~SH
          #!#{SHELL}
          # Keeps this package from taking the place of what is here already.
          set -e

          refuse() {
            echo "#{package}: not installing: $1" >&2
            exit 1
          }

          # A package of this name that is installed and is not this app.
          if [ #{replacing} ] && [ ! -e "#{root}/usr/lib/#{package}/fledge.cfg" ]; then
            refuse "another package named #{package} is installed, which this app would replace. To install the app, first run: #{remove} #{package}"
          fi

          for command in #{commands.map { |command| "'#{command}'" }.join(' ')}; do
            case "$(readlink "#{root}/usr/bin/$command" || true)" in
              ../lib/#{package}/*) continue ;;
            esac
            for folder in #{FOLDERS.join(' ')}; do
              if [ -e "#{root}$folder/$command" ] || [ -L "#{root}$folder/$command" ]; then
                refuse "$folder/$command is there already, and is not this app's."
              fi
            done
          done
        SH
      end
    end
  end
end
