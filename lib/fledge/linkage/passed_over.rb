# frozen_string_literal: true

module Fledge
  class Linkage
    class PassedOver < Data.define(:gem, :label, :path, :name) # :nodoc:
    end
  end
end
