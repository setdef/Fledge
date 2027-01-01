# frozen_string_literal: true

module Fledge
  class Linkage
    class GemBinaries < Data.define(:name, :label, :files, :for_other_rubies, :libraries, :removed, :compiled) # :nodoc:
      def paths
        files.keys
      end

      def file(path)
        GemFile.new(gem: name, name: File.basename(path))
      end

      def carried(library)
        paths.map { |path| file(path) }.find { |file| file.name.casecmp?(File.basename(library)) }
      end

      def carries_for_another_ruby?(library)
        for_other_rubies.any? { |path| file(path).name.casecmp?(library) }
      end

      def sonames
        files.values.filter_map(&:soname)
      end
    end
  end
end
