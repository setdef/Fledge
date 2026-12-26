# frozen_string_literal: true

require "tmpdir"
require_relative "../command"

module Fledge
  class MacSigning
    class Certificate # :nodoc:
      AD_HOC = "-"

      # A team's identifier, as the name of a certificate from Apple ends.
      TEAM = /\([A-Z0-9]{10}\)/

      # What codesign said of a signature, and the certificate it extracted.
      Signature = Data.define(:said, :der)

      # codesign lists the certificates that a name could stand for, each
      # with its team.
      def self.teamless(message)
        message.gsub(TEAM, "(...)")
      end

      def initialize(identity)
        @identity = identity
      end

      def team
        signature.said[/^TeamIdentifier=([A-Z0-9]+)$/, 1]
      end

      def der
        signature.der
      end

      # codesign alone knows which certificate a name stands for, since it
      # takes part of one, so it signs a file and is asked what it did.
      private def signature
        @signature ||= (@identity == AD_HOC) ? Signature.new(said: "", der: nil) : sign
      end

      # codesign writes each certificate to a file, the signer's as 0.
      private def sign
        Dir.mktmpdir("fledge-identity") do |folder|
          file = File.join(folder, "signed")
          File.write(file, "")
          codesign("--sign", @identity, "--timestamp=none", file)
          said = codesign("--display", "--verbose=2", "--extract-certificates=#{folder}/certificate", file)
          first = File.join(folder, "certificate0")
          Signature.new(said:, der: (File.binread(first) if File.file?(first)))
        end
      end

      private def codesign(*)
        Command.run("codesign", *, install: INSTALL)
      rescue Error => e
        raise Error, Certificate.teamless(e.message)
      end
    end
  end
end
