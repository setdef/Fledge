# frozen_string_literal: true

require_relative "../error"

module Fledge
  class MobileExtensions
    # The clang target triple of an iOS slice, which its rbconfig.rb records,
    # in its parts.
    class IOSTriple < Data.define(:arch, :version, :simulator) # :nodoc:
      def self.parse(triple)
        match = /\A(?<arch>[^-]+)-apple-ios(?<version>[\d.]+)(?<simulator>-simulator)?\z/.match(triple) or
          raise Error, "#{triple} is not a target triple of iOS"
        new(arch: match[:arch].to_s, version: match[:version].to_s, simulator: !match[:simulator].nil?)
      end
    end
  end
end
