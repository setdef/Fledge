# frozen_string_literal: true

require_relative "../config"
require_relative "../signing"

module Fledge
  class CrossBuild
    # A Mac app is built elsewhere only where no tool of Apple's takes part:
    # with nothing to compile and no identity to sign with.
    class Mac < Target # :nodoc:
      # Why what +options+ asks of signing can't be done: Apple's codesign
      # and notary service's tool run on a Mac.
      def signing_problems(options)
        [
          ("--sign signs a Mac app with Apple's codesign, which fledge build runs only on a Mac. #{WITHOUT}" if options.sign),
          ("--sign-command signs a Windows app with a command, and a Mac app is signed with --sign, on a Mac. #{WITHOUT}" if options.sign_command),
          (Signing::NOT_APPLE if options.notarize),
          (Signing::NO_PROFILE if options.provisioning_profile),
        ]
      end

      WITHOUT = "Build without it, or build on a Mac."

      AD_HOC = "Signed the app ad hoc: only a Mac signs it with your identity and has Apple notarize it."

      # What the person who downloads the app sees: macOS asks of a
      # windowed app what it does of any it can't check, and ends a program
      # started from a terminal.
      def signature(app, _installers)
        seen = if app.main.identity.windowed?
          "A Mac that downloads it says that Apple could not verify it is free of malware, and opens it only after its " \
            "person chooses Open Anyway in System Settings, under Privacy & Security."
        else
          "A Mac that downloads it in a web browser ends the program before it prints anything, until its person runs " \
            "xattr -dr com.apple.quarantine on the app's folder."
        end
        "#{AD_HOC} #{seen}"
      end

      # Why FLEDGE_SIGN_COMMAND, when it is set, can't be left unused.
      def environment_problem
        "FLEDGE_SIGN_COMMAND is set, and it signs only Windows apps, so the Mac app would go unsigned. " \
          "Unset it to build an unsigned app, or build on a Mac."
      end

      # Why the gem in +package+ can't be in the app: only a Mac compiles for
      # macOS, and the project keeps no file for it.
      def package_problem(package, reason: nil, args: [])
        "has an extension, which only a Mac compiles, since Apple's SDK may run only on a Mac, and #{reason}." if package.extensions?
      end

      def remedy
        "Run fledge vendor on a Mac, and bring its vendor/fledge folder here, with a commit or a copy, then build again. Or lock a build of " \
          "each for #{platform} if it publishes one (fledge bundle lock --add-platform #{platform}), or build the app on a Mac."
      end

      def config_problem(config)
        return if config.shipped_libraries(platform.os).empty?

        "#{Config::FILE}'s #{Config::AdditionalLicenseObligations.block('libraries')} copies macOS libraries from the computer " \
          "that builds, and only a Mac has them. Take libraries out, or build on a Mac."
      end
    end
  end
end
