# frozen_string_literal: true

require_relative "../command"
require_relative "certificate"
require_relative "universal_file"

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

      # What is said of a file that codesign signed, after its path.
      UNSOUND = "has no valid signature after codesign signed it, so macOS and Apple's notary service could refuse the app. " \
        "If a gem has the file, use another version of the gem, or compile the gem from its source. " \
        "If your project has it, compile it again, or leave it out of the app."

      def initialize(waits:, teamless:)
        @waits = waits
        @teamless = teamless
      end

      # codesign reads the Info.plist embedded in one part of a universal file,
      # and signs every part as if it had that one, or none. A part that has
      # another is signed right only by itself.
      def sign(options, files)
        run(*options, *files)
        refusals(files).each do |path, words|
          UniversalFile.at(path)&.change_parts { |parts| run(*options, *parts) }
          raise Error, "#{path} #{UNSOUND}\n#{words}" unless refusals([path]).empty?
        end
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

      # What codesign says of each of +files+ whose signature, or a part's, it
      # refuses. It is asked of one file at a time only when it refuses any.
      private def refusals(files)
        return {} unless refusal(files)

        files.to_h { |path| [path, refusal([path])] }.compact
      end

      private def refusal(files)
        run("--verify", "--strict", *files)
        nil
      rescue Error => e
        e.message
      end

      private def told(error)
        @teamless ? Error.new(Certificate.teamless(error.message)) : error
      end
    end
  end
end
