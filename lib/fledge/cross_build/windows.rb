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

      # What the person who downloads the app's setup program sees.
      def signature(_app, installers)
        UNSIGNED if installers.include?("nsis")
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
