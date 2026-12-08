# frozen_string_literal: true

# Runs the Ruby code given as chores --execute CODE, as rake --execute
# runs it.
module Chores
  VERSION = "1.0.0"

  def self.run(arguments)
    option, code = arguments
    abort "usage: chores --execute CODE" unless option == "--execute" && code

    TOPLEVEL_BINDING.eval(code)
  end
end
