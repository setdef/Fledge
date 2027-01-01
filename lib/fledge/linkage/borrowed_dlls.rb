# frozen_string_literal: true

module Fledge
  class Linkage
    # The DLLs that gems of a Windows app need of the gems they depend on.
    #
    # Windows gives a need the DLL already loaded under its file name,
    # whatever its case, and otherwise looks in no gem's folder for an app
    # (<tt>runtime/launcher/windows.c</tt>, +add_ruby_bin+). So such a need
    # is met on a condition that the gems' Ruby or the program has to keep,
    # which Fledge can't check, and can only tell whoever builds the app.
    class BorrowedDlls # :nodoc:
      # Where the documentation says how to load a DLL in time.
      GUIDE = "https://github.com/setdef/Fledge/blob/trunk/docs/how-to/native-gems.md#windows-the-dlls-that-a-gems-extension-needs"

      def initialize
        @carriers = {} # : Hash[String, String]
      end

      # Notes that a gem needs +library+ of the gem named +carrier+.
      def add(library, carrier)
        @carriers[library.downcase] ||= "#{library} of #{carrier}"
      end

      # The one warning that names every DLL noted, or none.
      def warnings
        return [] if @carriers.empty?

        them = @carriers.one? ? "it" : "them"
        warning = "Windows doesn't look in one gem's folder for a DLL that another gem needs. The app stops with a LoadError unless each of " \
          "these is loaded before the extension that needs it: #{@carriers.values.join(', ')}. To load #{them} in time, see #{GUIDE}"
        [warning]
      end
    end
  end
end
