# frozen_string_literal: true

module Fledge
  class Packages
    class Placeholder # :nodoc:
      def initialize(name)
        @name = name
      end

      def path
        "lib/fledge_app/#{@name}.rb"
      end

      def source
        "# Written by fledge build: #{@name} is the command this gem installs, and has no library.\n"
      end
    end
  end
end
