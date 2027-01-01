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
            name = name_of(path, binary) unless binary.program
            @files[name] ||= gem.file(path) if name
          end
        end
      end

      def find(need)
        @files[by_path? ? need.downcase : need]
      end

      def findable?(need)
        (@os == "darwin") ? need.start_with?("@rpath/") : @os != "android"
      end

      def by_path?
        WINDOWS.include?(@os)
      end

      # glibc's loader gives a need the loaded library whose SONAME it is
      # (_dl_map_object in glibc 2.39's elf/dl-load.c, lines 1959 to 1985).
      # dyld does so for an @rpath/ name that is a loaded image's install
      # name, before it searches a run path (Loader::getLoader in dyld-1378's
      # Loader.cpp, lines 797 to 808). musl's loader goes by the name of the
      # file that its search found (the shortname in musl 1.2.5's
      # ldso/dynlink.c, lines 1111 to 1116). Windows goes by the file's name
      # too, in any case. glibc's loader and dyld find a library by other names
      # as well, which don't count (docs/contributors/design/gems.md,
      # "Libraries that a dependency carries").
      private def name_of(path, binary)
        case @os
        when "linux" then binary.soname
        when "darwin" then binary.soname if findable?(binary.soname.to_s)
        when "linux-musl" then File.basename(path)
        when *WINDOWS then File.basename(path).downcase
        end
      end
    end
  end
end
