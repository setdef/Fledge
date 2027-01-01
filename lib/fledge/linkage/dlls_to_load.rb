# frozen_string_literal: true

module Fledge
  class Linkage
    # The DLLs that have to be loaded before the gems of a Windows app that
    # need them, when one of the gems needs a DLL of another.
    #
    # Windows gives a need the DLL already loaded under its file name,
    # whatever its case, and otherwise looks in no gem's folder for an app
    # (<tt>runtime/launcher/windows.c</tt>, +add_ruby_bin+). So such a need
    # is met on a condition that the gems' Ruby or the program has to keep,
    # which Fledge can't check, and can only tell whoever builds the app.
    #
    # A gem that needs no other gem's DLL may load those it carries itself,
    # which Fledge can't tell. So the warning lists one of them only when the
    # files of a gem that does need another's lead to it.
    class DllsToLoad # :nodoc:
      # Where the documentation says how to load a DLL in time.
      GUIDE = "https://github.com/setdef/Fledge/blob/trunk/docs/how-to/native-gems.md#windows-the-dlls-that-a-gems-extension-needs"

      def initialize
        @needs = {} # : Hash[GemFile, Array[GemFile]]
      end

      # Notes that +file+ needs +dll+, which its gem or another carries.
      def add(file, dll)
        @needs[file] = [*@needs[file], dll]
      end

      # The one warning that names every DLL to load, or none.
      def warnings
        dlls = in_order(needed_by_borrowers, Set.new)
        return [] if dlls.empty?

        them = dlls.one? ? "it" : "them"
        warning = "Windows doesn't look in gems' folders for the DLLs that their extensions need. The app stops with a LoadError unless each " \
          "of these is loaded before the files that need it: #{dlls.join(', ')}. To load #{them} in time, see #{GUIDE}"
        [warning]
      end

      # What the files of each gem that needs another's DLL need.
      private def needed_by_borrowers
        borrowers = @needs.filter_map { |file, dlls| file.gem if dlls.any? { |dll| dll.gem != file.gem } }
        @needs.select { |file, _| borrowers.include?(file.gem) }.values.flatten
      end

      # +dlls+ and all that they need in turn, each after those it needs and
      # once, but for those already in +reached+.
      private def in_order(dlls, reached)
        dlls.flat_map { |dll| reached.add?(dll) ? [*in_order(@needs.fetch(dll, []), reached), dll] : [] }
      end
    end
  end
end
