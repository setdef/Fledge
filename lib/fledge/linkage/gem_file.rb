# frozen_string_literal: true

module Fledge
  class Linkage
    class GemFile < Data.define(:gem, :name, :extension) # :nodoc:
      def to_s
        "#{name} of #{gem}"
      end
    end
  end
end
