# frozen_string_literal: true

require_relative "packed_file"

module Fledge
  class Packages
    # The shared libraries of an app folder's lib folder, which a runtime
    # holds as a file with symbolic links to it: the name the library gives
    # itself, which the launcher opens and a compiled file asks the system
    # for, and the name a linker looks for, with no version. A package that
    # can't hold a link holds each library under its own name alone, so
    # that it isn't there twice.
    class SharedLibraries
      # A name a linker looks for: libfoo.so, or a .dylib with no version
      # before the suffix.
      FOR_LINKERS = /(?:\.so|(?<!\.\d)\.dylib)\z/

      # The libraries of the app folder at +folder+. A Windows app has no
      # lib folder of them.
      def initialize(folder)
        @lib = File.join(folder, "lib")
      end

      # What the package holds in place of each of the libraries' names, by
      # the name's path in the app: a PackedFile, or +nil+ for a name it
      # leaves out.
      def files
        groups = links.group_by { |name| File.realpath(path(name)) }
        groups.map { |target, names| one_name(target, names) }.reduce({}, :merge)
      end

      private def links
        return [] unless File.directory?(@lib)

        Dir.children(@lib).select { |name| File.symlink?(path(name)) && File.file?(path(name)) }
      end

      # Of the versioned names, the shortest is the one a library gives
      # itself, as libfoo.so.1 is beside libfoo.so.1.2; a library with no
      # such link is a file of that name already. On Linux, a linker reads
      # a linker script, a text file, in place of a library. macOS's linker
      # reads none, and an extension there links no libruby.
      private def one_name(target, names)
        for_linkers, versioned = names.partition { |name| name.match?(FOR_LINKERS) }
        own = versioned.min_by(&:length) || File.basename(target)
        left_out = [File.basename(target), *names].to_h { |name| ["lib/#{name}", nil] }
        scripts = for_linkers.select { |name| name.end_with?(".so") }.to_h { |name| ["lib/#{name}", PackedFile.of("lib/#{name}", "INPUT(#{own})\n")] }
        left_out.merge(scripts, "lib/#{own}" => PackedFile.new(path: "lib/#{own}", mode: 0o755, source: target, content: nil))
      end

      private def path(name)
        File.join(@lib, name)
      end
    end
  end
end
