# frozen_string_literal: true

require_relative "../config"
require_relative "../signing"

module Fledge
  class CrossBuild
    class Windows < Target # :nodoc:
      # A Windows app holds no link, and no file it marks executable.
      def disk
        Disk.new
      end

      UNSIGNED = "The setup program isn't signed. On a computer that downloads it, Windows says that it protected the PC, " \
        "and runs the setup program only after its person chooses More info, then Run anyway."

      UNSIGNED_PACKAGE = "The MSIX package isn't signed. A person can't install it by opening it: an administrator installs " \
        "it with PowerShell's Add-AppxPackage -AllowUnsigned."

      PACKAGE_TO_SIGN = "The MSIX package isn't signed, and Windows installs it only once you or the Microsoft Store signs it."

      # What the person who downloads each of the app's installers sees.
      def signature(app, installers)
        said = [(UNSIGNED if installers.include?("nsis")), (unsigned_package(app.config) if installers.include?("msix"))].compact
        said.join(" ") unless said.empty?
      end

      # An unsigned package is for -AllowUnsigned, unless +config+ keeps it
      # for someone to sign (Msix::UNSIGNED_OID).
      private def unsigned_package(config)
        (config.windows&.msix_allow_unsigned == false) ? PACKAGE_TO_SIGN : UNSIGNED_PACKAGE
      end

      # Why what +options+ asks of signing can't be done: signtool runs on
      # Windows, where it signs an app for either processor, and a command
      # of the developer's runs on any computer.
      def signing_problems(options)
        [
          (THUMBPRINT if options.sign && !@host.windows?),
          (Signing::NOT_APPLE if options.notarize),
        ]
      end

      THUMBPRINT = "--sign signs a Windows app with signtool, which fledge build runs only on Windows. Sign it with a command of " \
        "your own, as --sign-command \"COMMAND %1\", build without it, or build on a Windows computer."

      def config_problem(config)
        return unless config.visual_c_runtime == "local"

        "#{Config::FILE}'s #{Config::AdditionalLicenseObligations.block('visual-c-runtime')} copies Microsoft's DLLs from the " \
          "computer that builds, and this one has none for #{platform}. Write windows { visual-c-runtime central } in their place, " \
          "or build on #{computer}."
      end

      def package_problem(package, reason: nil, args: [])
        compiling_problem(package, args)
      end
    end
  end
end
