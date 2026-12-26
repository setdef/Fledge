# frozen_string_literal: true

require_relative "../config"
require_relative "../llvm_mingw"
require_relative "../mobile_extensions/rust"
require_relative "../native_build/windows_tools"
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

      # Why the gem in +package+ can't be compiled for Windows here, where
      # llvm-mingw compiles what mkmf, CMake, or a +configure+ script builds,
      # and links what the developer's Rust compiles.
      def package_problem(package, reason: nil, args: [])
        return unless package.extensions?
        return super if @host.windows?

        why = LlvmMingw.problem(@host)
        return "has an extension to compile. #{why}" if why

        language_problem(package) || option_problem(package, args)
      end

      # The gems whose presence among a gem's dependencies says how its
      # extension is built.
      RUST = "rb_sys"
      FFI_COMPILER = "ffi-compiler"

      private def language_problem(package)
        spec = package.spec
        needs = spec.runtime_dependencies.map(&:name)
        if needs.include?(RUST) || spec.extensions.any? { |path| File.basename(path) == "Cargo.toml" }
          MobileExtensions::Rust.lacking(NativeBuild::WindowsTools::RUST.fetch(platform.name), env: {})
        elsif needs.include?(FFI_COMPILER)
          "has a library that ffi-compiler builds, which takes the ffi gem compiled for the computer that builds and for #{platform} both, " \
            "so fledge build compiles it only for the computer it runs on."
        end
      end
    end
  end
end
