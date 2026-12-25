# frozen_string_literal: true

require_relative "disk/from_git"

module Fledge
  class Disk # :nodoc:
    def keeps_links?
      true
    end

    def recorded(folder, entries)
      entries
    end
  end
end
