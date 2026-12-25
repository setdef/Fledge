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

      # Why what +options+ asks of signing can't be done: Windows'
      # signing tools and commands run on Windows, where they sign an app
      # for either processor.
      def signing_problems(options)
        [
          (only_on_windows("--sign signs a Windows app with a tool") if options.sign && !@host.windows?),
          (only_on_windows("--sign-command signs a Windows app with a command") if options.sign_command && !@host.windows?),
          (Signing::NOT_APPLE if options.notarize),
        ]
      end

      # Why FLEDGE_SIGN_COMMAND, when it is set, can't be left unused.
      def environment_problem
        return if @host.windows?

        "FLEDGE_SIGN_COMMAND is set, and fledge build runs it only on Windows, so the app would go unsigned. " \
          "Unset it to build an unsigned app, or build on a Windows computer."
      end

      def config_problem(config)
        return unless config.visual_c_runtime == "local"

        "#{Config::FILE}'s #{Config::AdditionalLicenseObligations.block('visual-c-runtime')} copies Microsoft's DLLs from the " \
          "computer that builds, and this one has none for #{platform}. Write windows { visual-c-runtime central } in their place, " \
          "or build on #{computer}."
      end

      private def only_on_windows(what)
        "#{what} fledge build runs only on Windows. Build without it, or build on a Windows computer."
      end
    end
  end
end
