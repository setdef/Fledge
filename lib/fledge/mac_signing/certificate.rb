# frozen_string_literal: true

require "tmpdir"
require_relative "../command"

module Fledge
  class MacSigning
    class Certificate # :nodoc:
      AD_HOC = "-"

      # A team's identifier, as the name of a certificate from Apple ends.
      TEAM = /\([A-Z0-9]{10}\)/

      def initialize(identity)
        @identity = identity
      end

      def team
        return if @identity == AD_HOC

        said[/^TeamIdentifier=([A-Z0-9]+)$/, 1]
      end

      # codesign alone knows which certificate a name stands for, since it
      # takes part of one, so it signs a file and is asked what it did.
      private def said
        @said ||= Dir.mktmpdir("fledge-identity") do |folder|
          file = File.join(folder, "signed")
          File.write(file, "")
          codesign("--sign", @identity, "--timestamp=none", file)
          codesign("--display", "--verbose=2", file)
        end
      end

      # codesign lists the certificates that a name could stand for, each
      # with its team.
      private def codesign(*)
        Command.run("codesign", *, install: INSTALL)
      rescue Error => e
        raise Error, e.message.gsub(TEAM, "(...)")
      end
    end
  end
end
