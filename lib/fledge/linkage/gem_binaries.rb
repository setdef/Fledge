# frozen_string_literal: true

module Fledge
  class Linkage
    class GemBinaries < Data.define(:name, :label, :files, :another_rubys, :libraries, :removed, :compiled) # :nodoc:
      def paths
        files.keys
      end

      def file(path)
        GemFile.new(gem: name, name: File.basename(path), extension: extension?(path))
      end

      def carried(library)
        paths.map { |path| file(path) }.find { |file| file.name.casecmp?(File.basename(library)) }
      end

      def called(name)
        files.merge(another_rubys).select { |path, binary| !binary.program && yield(File.basename(path)) == name }
      end

      # Ruby on Windows requires only a file whose name ends with .so
      # (loadable_ext in Ruby 4.1.0's load.c), and starts it by the function
      # named for what its name has before the first dot (init_funcname_len in
      # dln.c). A gem can carry a DLL called .so that has no such function, for
      # FFI, as sassc 2.4.0 does.
      private def extension?(path)
        File.extname(path) == ".so" && files.fetch(path).extension_names.include?(File.basename(path)[/\A[^.]*/].to_s)
      end
    end
  end
end
