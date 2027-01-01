# frozen_string_literal: true

require_relative "refusals"

module Fledge
  class Linkage
    class BorrowableRefusals < Refusals # :nodoc:
      private def gems
        "#{super}, nor a gem it depends on"
      end

      private def ways_to_come_by(needed)
        "#{super}, depends #{on_a_gem_that_carries(needed)}"
      end

      private def or_depend(needed)
        " Or have the gem depend #{on_a_gem_that_carries(needed)}."
      end

      private def on_a_gem_that_carries(needed)
        "(add_dependency in its gemspec) on a gem that carries #{needed.them}"
      end
    end
  end
end
