# frozen_string_literal: true

require_relative "../error"
require_relative "../signing"

module Fledge
  class CrossBuild
    class Linux < Target # :nodoc:
      # Why what +options+ asks of signing can't be done, or nothing: a
      # Linux app carries no signature, on any computer.
      def signing_problems(options)
        Signing.for(platform, options.sign, command: options.sign_command, notarize: options.notarize)
        []
      rescue Error => e
        [e.message]
      end

      # Why FLEDGE_SIGN_COMMAND, when it is set, can't be left unused.
      def environment_problem
        "FLEDGE_SIGN_COMMAND is set, and a Linux app carries no signature for its system to check, so the command " \
          "would sign nothing. Unset it to build the app."
      end
    end
  end
end
