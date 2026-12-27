# frozen_string_literal: true

require_relative "../desktop_entry"

module Fledge
  module LinuxPackage
    # Where a windowed app's package puts the app, and how a person
    # reaches it: the folder under /usr/lib, and a desktop entry and icons
    # where desktops look. The package is named for the app's identifier in
    # lower case, which no distribution's package shares by chance, and which
    # Debian Policy 5.6.7 allows (letters, digits, plus, minus, and full
    # stops).
    class Desktop < Data.define(:identity) # :nodoc:
      def package
        identity.identifier.to_s.downcase
      end

      # A windowed app is started from the desktop, and has no command.
      def commands
        []
      end

      # A windowed app's package has no script (Guard), since its name is its
      # identifier.
      def guard(_manager)
        nil
      end

      # Where the file at +path+ in the app's folder is installed, or +nil+
      # for one the package installs another way. The +share+ folder goes
      # into /usr/share.
      def place(path)
        return if path == entry_name || path == "share"

        path.start_with?("share/") ? "usr/#{path}" : File.join("usr/lib", package, path).delete_suffix("/")
      end

      # Puts into +tree+ the desktop entry, which runs the installed program.
      def add(tree)
        program = File.join("/usr/lib", package, identity.name)
        tree.file("usr/share/applications/#{entry_name}", DesktopEntry.new(identity).text(program:))
      end

      private def entry_name
        "#{identity.identifier}.desktop"
      end
    end
  end
end
