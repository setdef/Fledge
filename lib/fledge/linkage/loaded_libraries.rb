# frozen_string_literal: true

module Fledge
  class Linkage
    class LoadedLibraries # :nodoc:
      WINDOWS = %w[windows windows-arm64].freeze

      def initialize(os, gems)
        @os = os
        @files = {} # : Hash[String, GemFile]
        gems.each do |gem|
          gem.files.each do |path, binary|
            name = name_of(path, binary)
            @files[name] ||= gem.file(path) if name
          end
        end
      end

      def find(need)
        @files[by_path? ? need.downcase : need]
      end

      def by_path?
        WINDOWS.include?(@os)
      end

      # glibc's loader gives a need the loaded library whose SONAME it is
      # (_dl_map_object in glibc 2.39's elf/dl-load.c, lines 1959 to 1985).
      # dyld does so for an @rpath/ name that is a loaded image's install
      # name, before it searches a run path (Loader::getLoader in dyld-1378's
      # Loader.cpp, lines 797 to 808). Windows goes by the file name, in any
      # case.
      private def name_of(path, binary)
        case @os
        when "linux" then binary.soname
        when "darwin" then binary.soname if binary.soname.to_s.start_with?("@rpath/")
        when *WINDOWS then File.basename(path).downcase
        end
      end
    end
  end
end
