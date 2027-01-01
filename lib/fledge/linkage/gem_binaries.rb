# frozen_string_literal: true

module Fledge
  class Linkage
    class GemBinaries < Data.define(:name, :label, :files, :for_other_rubies, :libraries, :removed, :compiled) # :nodoc:
      def paths
        files.keys
      end

      def carries?(library)
        [*paths, *for_other_rubies].any? { |path| File.basename(path).casecmp?(File.basename(library)) }
      end

      def sonames
        files.values.filter_map(&:soname)
      end
    end
  end
end
