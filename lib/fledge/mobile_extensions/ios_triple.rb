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

      # The words that aim clang at the slice, whose compiler then gives its
      # target (<tt>clang -v</tt>) as a Mac's does, arm64-apple-darwin, which
      # is also the host in the slice's RbConfig. mini_portile2 passes that
      # name to a <tt>configure</tt> script. Given the triple, it would pass a
      # name that config.sub refuses for the Simulator, and for a device one
      # by which libtool doesn't know the system.
      def clang_flags
        ["-target", "#{arch}-apple-darwin", "-m#{simulator ? 'ios-simulator' : 'iphoneos'}-version-min=#{version}"]
      end
    end
  end
end
