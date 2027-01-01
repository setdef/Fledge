# frozen_string_literal: true

require_relative "../command"
require_relative "certificate"

module Fledge
  class MacSigning
    class Codesign # :nodoc:
      # What codesign prints when Apple's timestamp server did not answer
      # or sent no timestamp: the Security framework's descriptions of
      # errSecTimestampServiceNotAvailable and errSecTimestampMissing
      # (<Security/SecBase.h>), the two VS Code signs again for.
      TIMESTAMP_FAILURES = ["The timestamp service is not available.", "A timestamp was expected but was not found."].freeze

      # As Defold waits: five runs in all.
      WAITS = [5, 10, 20, 40].freeze

      def initialize(waits:, teamless:)
        @waits = waits
        @teamless = teamless
      end

      # Signing again is safe: every run has --force, which replaces a signature
      # already made.
      def run(*)
        waits = @waits
        begin
          Command.run("codesign", *, install: INSTALL)
        rescue Error => e
          wait, *waits = waits
          raise told(e) unless wait && TIMESTAMP_FAILURES.any? { |failure| e.message.include?(failure) }

          sleep(wait)
          retry
        end
      end

      private def told(error)
        @teamless ? Error.new(Certificate.teamless(error.message)) : error
      end
    end
  end
end
