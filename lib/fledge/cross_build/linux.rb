# frozen_string_literal: true

require_relative "../error"
require_relative "../signing"

module Fledge
  class CrossBuild
    class Linux < Target # :nodoc:
      # Why what +options+ asks of signing can't be done, or nothing: a
      # Linux app carries no signature, on any computer.
      def signing_problems(options)
        Signing.for(platform, options.sign, command: options.sign_command, notarize: options.notarize)
        []
      rescue Error => e
        [e.message]
      end

      # Why FLEDGE_SIGN_COMMAND, when it is set, can't be left unused.
      def environment_problem
        "FLEDGE_SIGN_COMMAND is set, and a Linux app carries no signature for its system to check, so the command " \
          "would sign nothing. Unset it to build the app."
      end

      # The platforms that gems are compiled for on macOS and another Linux.
      COMPILED = %w[x86_64-linux aarch64-linux].freeze

      # Why the gem in +package+ can't be compiled for the platform here.
      def package_problem(package, reason: nil, args: [])
        return super unless COMPILED.include?(platform.name)
        return compiling_problem(package, args) unless @host.windows?

        "has an extension to compile, which fledge build does for #{platform} on Linux and macOS, and not on Windows." if package.extensions?
      end
    end
  end
end
