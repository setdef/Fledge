# frozen_string_literal: true

module Fledge
  class Linkage
    class GemBinaries < Data.define(:name, :label, :files, :for_other_rubies, :libraries, :removed, :compiled) # :nodoc:
      def paths
        files.keys
      end

      def carries?(library)
        named?(library, paths)
      end

      def carries_for_another_ruby?(library)
        named?(library, for_other_rubies)
      end

      def sonames
        files.values.filter_map(&:soname)
      end

      private def named?(library, paths)
        paths.any? { |path| File.basename(path).casecmp?(File.basename(library)) }
      end
    end
  end
end
