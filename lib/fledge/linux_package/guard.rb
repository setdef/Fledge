# frozen_string_literal: true

module Fledge
  module LinuxPackage
    # The script of a console app's package that the package manager runs
    # before it unpacks the package, and which refuses to install it where it
    # would take the place of something else. A package manager by itself
    # refuses only a file that another package lists, and takes a package of
    # the same name for an older or newer one of the app's.
    #
    # +package+ and each of +commands+ are words a shell reads as themselves
    # (Shell, Packages::Command::WORD), +origin+ (Origin) tells whether an
    # installed package of the name is this app, and +manager+ (Manager) is
    # what differs by package manager.
    class Guard < Data.define(:package, :commands, :origin, :manager) # :nodoc:
      # A package manager, to the script: +replacing+, the condition by which
      # it knows that a package of its name is installed, +publisher_of+, the
      # command that prints an installed package's publisher, +remove+, the
      # command that removes a package, and +root+, the variable that holds
      # the folder of the system it installs into, or nothing.
      Manager = Data.define(:replacing, :publisher_of, :remove, :root)

      # The folders that distributions put commands in, and that the app's
      # link would come before or replace. The administrator's /usr/local
      # comes before the app's /usr/bin.
      FOLDERS = %w[/usr/bin /usr/sbin /usr/games /bin /sbin].freeze

      # What runs the script.
      SHELL = "/bin/sh"

      # What takes out of another package's publisher, which somebody else
      # wrote, what a terminal could act on: the control characters, and, as
      # UTF-8, those from U+0080 to U+009F and those that reorder the text of
      # a line.
      PRINTABLE = "LC_ALL=C tr -d '[:cntrl:]' | LC_ALL=C sed " \
        "'s/\\xc2[\\x80-\\x9f]//g; s/\\xe2\\x80[\\xaa-\\xae]//g; s/\\xe2\\x81[\\xa6-\\xa9]//g'"

      def to_s
        [head, another_app, taken_commands].join("\n")
      end

      private def head
        <<~SH
          #!#{SHELL}
          # Keeps this package from taking the place of what is here already.
          set -e

          refuse() {
            printf '%s\\n' "#{package}: not installing: $1" >&2
            exit 1
          }
        SH
      end

      private def another_app
        <<~SH
          # A package of this name that is installed and is another app.
          if [ #{manager.replacing} ]; then
            publisher=$(#{manager.publisher_of} #{package} 2>/dev/null) || publisher=
            if #{origin.another(package, root: manager.root)}; then
              publisher=$(printf '%s' "$publisher" | #{PRINTABLE})
              refuse "another package named #{package} is installed${publisher:+, published by $publisher}, which this app would replace. To install the app, first run: #{manager.remove} #{package}"
            fi
          fi
        SH
      end

      private def taken_commands
        root = manager.root
        <<~SH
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
