# frozen_string_literal: true

module Fledge
  class Linkage
    # The DLLs that have to be loaded before the gems of a Windows app that
    # need them, when one of the gems needs a DLL of another.
    #
    # Windows gives a need the DLL already loaded under its file name,
    # whatever its case, and otherwise looks in no gem's folder for an app
    # (<tt>runtime/launcher/windows.c</tt>, +add_ruby_bin+). So such a need
    # is met on a condition that the gems' Ruby or the program has to keep.
    # Fledge can't check it, so the warning says how whoever builds the app can.
    #
    # Ruby loads a gem's extension by its path as it requires the gem. So the
    # extension of a gem that another depends on is loaded in time once that
    # gem is required first, which this takes for granted, as Linkage#problems
    # does. What the extension itself needs is then loaded too.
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
        dlls = dlls_of_borrowers
        return [] if dlls.empty?

        these, them = dlls.one? ? ["this DLL", "it"] : ["these DLLs", "them"]
        warning = "The app's gems need #{these}, which Windows finds only once Ruby code has loaded #{them}: #{dlls.join(', ')}. Some gems " \
          "load their DLLs themselves, and Fledge can't tell whether these do. To find out, start the app on Windows and have it require " \
          "all its gems. If it stops with a LoadError that says \"126: The specified module could not be found.\", a DLL wasn't loaded in " \
          "time. Otherwise you have nothing to do. To load a DLL in time, see #{GUIDE}"
        [warning]
      end

      # What has to be loaded for each gem that needs another's DLL, each DLL
      # once and after those it needs.
      private def dlls_of_borrowers
        borrowers = @needs.keys.select { |file| needs_of(file, file.gem).any? { |dll| dll.gem != file.gem } }.to_set(&:gem)
        reached = Set.new # : Set[GemFile]
        @needs.keys.select { |file| borrowers.include?(file.gem) }.flat_map { |file| in_order(file, file.gem, reached) }
      end

      # What +file+ needs and all that those need in turn, when it is loaded for
      # +gem+, but for those already in +reached+.
      private def in_order(file, gem, reached)
        needs_of(file, gem).flat_map { |dll| reached.add?(dll) ? [*in_order(dll, gem, reached), dll] : [] }
      end

      # The DLLs that +file+ needs, but for the extensions of the gems that
      # +gem+ depends on.
      private def needs_of(file, gem)
        @needs.fetch(file, []).reject { |dll| dll.extension && dll.gem != gem }
      end
    end
  end
end
