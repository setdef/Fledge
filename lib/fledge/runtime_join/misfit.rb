# frozen_string_literal: true

require_relative "../error"

module Fledge
  class RuntimeJoin
    # Why a kit can't be fitted to a ruby, as the end of a sentence about
    # the ruby, which RuntimeJoin::Ruby#refuse begins.
    class Misfit < Error # :nodoc:
    end
  end
end
