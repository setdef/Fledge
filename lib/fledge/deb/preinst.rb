# frozen_string_literal: true

module Fledge
  module Deb
    # The preinst script of a console app's package, which dpkg runs before
    # it unpacks the package (Debian Policy 6.5), and which refuses to
    # install it where it would take the place of something else. dpkg by
    # itself would refuse only a file that another package lists under the
    # same path: it replaces an alternative's link, a file that no package
    # owns, and, where /usr is merged, a file a package lists in /bin,
    # without a word, and apt takes a package of the same name for an
    # older or newer one of the app's.
    #
    # +package+ and each of +commands+ are words a shell reads as
    # themselves (Deb::Shell, Packages::Command::WORD).
    class Preinst < Data.define(:package, :commands) # :nodoc:
      # The folders under DPKG_ROOT, which dpkg sets for a script it runs
      # outside the system it installs into, that Debian and Ubuntu put
      # commands in, and that the app's link would come before or replace.
      # The administrator's /usr/local comes before the app's /usr/bin.
      FOLDERS = %w[/usr/bin /usr/sbin /usr/games /bin /sbin].freeze

      def to_s
        <<~SH
          #!/bin/sh
          # Keeps this package from taking the place of what is here already.
          set -e

          refuse() {
            echo "#{package}: not installing: $1" >&2
            exit 1
          }

          # A package of this name that is installed and is not this app.
          if [ "$1" = upgrade ] && [ ! -e "$DPKG_ROOT/usr/lib/#{package}/fledge.cfg" ]; then
            refuse "another package named #{package} is installed, which this app would replace. To install the app, first run: apt remove #{package}"
          fi

          for command in #{commands.map { |command| "'#{command}'" }.join(' ')}; do
            case "$(readlink "$DPKG_ROOT/usr/bin/$command" || true)" in
              ../lib/#{package}/*) continue ;;
            esac
            for folder in #{FOLDERS.join(' ')}; do
              if [ -e "$DPKG_ROOT$folder/$command" ] || [ -L "$DPKG_ROOT$folder/$command" ]; then
                refuse "$folder/$command is there already, and is not this app's."
              fi
            done
          done
        SH
      end
    end
  end
end
