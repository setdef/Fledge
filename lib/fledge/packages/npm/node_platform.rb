# frozen_string_literal: true

require_relative "../package"

module Fledge
  class Packages
    class Npm < Package
      # A platform as Node names it: its +process.platform+,
      # +process.arch+, and, on Linux, C library.
      class NodePlatform < Data.define(:os, :cpu, :libc)
        ##
        # :attr_reader: os
        # +darwin+, +linux+, or +win32+.

        ##
        # :attr_reader: cpu
        # +arm64+ or +x64+.

        ##
        # :attr_reader: libc
        # +glibc+ or +musl+ on Linux, and +nil+ elsewhere.

        # The NodePlatform of the Fledge::Platform +platform+.
        def self.of(platform)
          cpu = (platform.cpu == "x86_64") ? "x64" : "arm64"
          return new(os: "win32", cpu:, libc: nil) if platform.windows?
          return new(os: "darwin", cpu:, libc: nil) if platform.os == "darwin"

          new(os: "linux", cpu:, libc: platform.musl? ? "musl" : "glibc")
        end

        # The name of the platform, which ends its package's name, such as
        # <tt>linux-x64</tt> or <tt>linux-x64-musl</tt>.
        def to_s
          [os, cpu, *("musl" if libc == "musl")].join("-")
        end
      end
    end
  end
end
