# frozen_string_literal: true

require_relative "../error"
require_relative "msys2"
require_relative "toolchain"

module Fledge
  class NativeBuild
    # What a Windows computer compiles gems with, MSYS2, and what a build says
    # to somebody who lacks it or some of its packages (Msys2Packages). Fledge
    # installs none of them. SystemToolchain answers the same on macOS and Linux.
    class Msys2Toolchain # :nodoc:
      # Takes +packages+, and +find+, which answers the folder of the
      # computer's MSYS2, or +nil+.
      def initialize(packages, find:)
        @packages = packages
        @find = find
      end

      # The folder of the computer's MSYS2, or +nil+.
      def msys2
        @msys2 ||= @find.call
      end

      # Raises Fledge::GemError, which names each of +packages+ (by gem), the
      # app's gems to compile, when there is no MSYS2.
      def check(packages)
        return if msys2

        raise GemError.new(without_msys2(packages.to_h { |gem, package| [gem.to_s, package.spec.metadata] }), gems: packages.keys.map(&:name))
      end

      # What to say after a gem with +metadata+ failed to compile on a computer
      # that lacks +missing+ (Toolchain.missing), or +nil+ when neither those
      # nor a package that the gem asks for is missing.
      def advice(missing, metadata)
        root = msys2.to_s
        lacking = @packages.lacking(metadata, root:)
        packages = @packages.having(missing.keys) + lacking
        return if packages.empty?

        [
          *(Toolchain.lack(missing) unless missing.empty?),
          *(uninstalled(lacking) unless lacking.empty?),
          "Run this in the shell of the MSYS2 in #{Msys2.windows(root)}, then build again:",
          command(packages),
        ].join("\n")
      end

      # What to say of +gems+, the metadata of each by what a message calls it.
      private def without_msys2(gems)
        asked = gems.transform_values { |metadata| @packages.asked_by(metadata) }
        [
          "This computer has no MSYS2, which Fledge compiles gems with on Windows. These gems of the app have to be compiled:",
          *asked.map { |gem, names| "  #{gem}#{" (its gemspec asks for MSYS2's #{names.join(' and ')})" unless names.empty?}" },
          "Install MSYS2 from https://msys2.org/, or with ridk install if your Ruby is RubyInstaller's. Then run this in MSYS2's shell, and build again:",
          command(@packages.having + asked.values.flatten),
        ].join("\n")
      end

      private def uninstalled(packages)
        "The gem's gemspec asks for MSYS2's #{packages.join(' and ')}, which #{(packages.size == 1) ? "isn't" : "aren't"} installed."
      end

      # The line that installs +packages+ and passes over those installed. The
      # shell would read the < or > of a version as a redirection.
      private def command(packages)
        words = packages.uniq.map { |package| package.match?(/[<>]/) ? "'#{package}'" : package }
        "  pacman -S --needed #{words.join(' ')}"
      end
    end
  end
end
