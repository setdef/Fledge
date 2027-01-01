# frozen_string_literal: true

module Fledge
  class Linkage
    class NothingLoaded # :nodoc:
      def find(_need)
        nil
      end

      def findable?(_need)
        false
      end

      def passed_over(_need)
        []
      end

      def by_path?
        false
      end
    end
  end
end
