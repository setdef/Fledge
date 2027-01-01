# frozen_string_literal: true

module Fledge
  class Linkage
    class GemBinaries < Data.define(:name, :label, :files, :libraries, :removed, :compiled) # :nodoc:
      def paths
        files.keys
      end

      def file_names
        paths.map { |path| File.basename(path).downcase }
      end

      def carries?(library)
        file_names.include?(library.downcase)
      end

      def sonames
        files.values.filter_map(&:soname)
      end
    end
  end
end
