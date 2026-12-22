# frozen_string_literal: true

module Fledge
  class Assembly
    # Leaves each shared library of the app's lib folder under one name,
    # with no symbolic link, since npm and pip drop the links of a package
    # as they unpack it. A shared library of a runtime is a file with
    # links to it: the name it gives itself, which the launcher opens and
    # a compiled file asks the system for, and the name a linker searches
    # for, with no version.
    class LibraryLinks # :nodoc:
      # A name a linker searches for: libfoo.so, or a .dylib with no
      # version before the suffix.
      FOR_LINKERS = /(?:\.so|(?<!\.\d)\.dylib)\z/

      # The libraries in +lib+, the app's lib folder.
      def initialize(lib)
        @lib = lib
      end

      # Moves each library to the name it gives itself, and keeps the
      # linker's name, on Linux, as a linker script that names it: a text
      # file that GNU ld, gold, and lld read in place of a library. macOS's
      # linker reads none, and finds a library by its versioned name.
      def unlink
        links.group_by { |name| File.realpath(path(name)) }.each { |target, names| keep_one(target, names) }
      end

      # A Windows app keeps its libraries elsewhere, and has no lib folder.
      private def links
        return [] unless File.directory?(@lib)

        Dir.children(@lib).select { |name| File.symlink?(path(name)) && File.file?(path(name)) }
      end

      # Of the versioned links, the shortest is the name a library gives
      # itself, as libfoo.so.1 is beside libfoo.so.1.2; a library with
      # none is a file of that name already.
      private def keep_one(target, names)
        for_linkers, versioned = names.partition { |name| name.match?(FOR_LINKERS) }
        own = versioned.min_by(&:length) || File.basename(target)
        names.each { |name| File.delete(path(name)) }
        File.rename(target, path(own))
        for_linkers.each { |name| File.write(path(name), "INPUT(#{own})\n") if name.end_with?(".so") }
      end

      private def path(name)
        File.join(@lib, name)
      end
    end
  end
end
