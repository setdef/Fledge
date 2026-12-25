# frozen_string_literal: true

require_relative "../binary"
require_relative "../config"
require_relative "../signing"

module Fledge
  class CrossBuild
    # A Mac app is built elsewhere only where copying files makes it: a
    # console app, with nothing of a Mac's to compile, read, change, or
    # sign.
    class Mac < Target # :nodoc:
      # A windowed Mac app is a bundle, which Apple's tools write and sign.
      def app_problem(app, on:)
        return unless app.main.identity.windowed?

        "fledge build can't build a windowed app for #{platform} on #{on} yet, since it makes a Mac app's bundle with " \
          "Apple's tools. Build it on #{computer}."
      end

      # Why what +options+ asks of signing can't be done: Apple's codesign
      # and notary service's tool run on a Mac.
      def signing_problems(options)
        [
          ("--sign signs a Mac app with Apple's codesign, which fledge build runs only on a Mac. #{WITHOUT}" if options.sign),
          ("--sign-command signs a Windows app with a command, and a Mac app is signed with --sign, on a Mac. #{WITHOUT}" if options.sign_command),
          (Signing::NOT_APPLE if options.notarize),
        ]
      end

      WITHOUT = "Build without it, or build on a Mac."

      # Why FLEDGE_SIGN_COMMAND, when it is set, can't be left unused.
      def environment_problem
        "FLEDGE_SIGN_COMMAND is set, and it signs only Windows apps, so the Mac app would go unsigned. " \
          "Unset it to build an unsigned app, or build on a Mac."
      end

      def config_problem(config)
        return if config.shipped_libraries(platform.os).empty?

        "#{Config::FILE}'s #{Config::AdditionalLicenseObligations.block('libraries')} copies macOS libraries from the computer " \
          "that builds, and only a Mac has them. Take libraries out, or build on a Mac."
      end

      # A Mac's compiled files are read and changed with a Mac's tools.
      def package_problem(package)
        return super if package.extensions?

        compiled = package.gem_files.each_value.any? { |content| Binary.format_of(content.byteslice(0, 8).to_s) == :macho }
        "holds compiled files for macOS, which fledge build can't check yet on another system." if compiled
      end

      # A Mac gem's build holds what a Mac has to read, so locking one
      # doesn't help.
      def remedy
        "Build the app on #{computer}."
      end
    end
  end
end
