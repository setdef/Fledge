# frozen_string_literal: true

require_relative "../../error"

module Fledge
  class CLI
    class CommandLine
      # A command line that the spec does not take, with the words that
      # name the command it reached, whose usage goes with the message.
      class Mistake < UsageError
        # The words that name the command the line reached.
        attr_reader :path

        # A mistake that +message+ describes, in a line of the command that
        # the words +path+ name.
        def initialize(message, path)
          @path = path
          super(message, command: ["fledge", *path].join(" "))
        end
      end
    end
  end
end
