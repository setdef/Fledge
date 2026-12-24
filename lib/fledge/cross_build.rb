# frozen_string_literal: true

require_relative "binary"
require_relative "config"
require_relative "error"
require_relative "installers"
require_relative "signing"

module Fledge
  # A build on one Fledge::Platform, +computer+, of an app for another or
  # the same, +target+. When they differ, the build does what copying files
  # does and nothing that takes the target's tools: this class holds what
  # differs, so that the rest of a build is given the target and never asks
  # which computer it is on. When they are the same, every answer is a
  # plain build's.
  #
  # === Examples
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   linux = Fledge::Platform.find("x86_64-linux")
  #   windows = Fledge::Platform.find("x64-mingw-ucrt")
  #   build = Fledge::CrossBuild.new(computer: linux, target: windows)
  #   build.cross?      # => true
  #   build.installers? # => false
  #--
  # SPDX-SnippetEnd
  #++
  class CrossBuild < Data.define(:computer, :target)
    ##
    # :attr_reader: computer
    # The Fledge::Platform of the computer that builds.

    ##
    # :attr_reader: target
    # The Fledge::Platform the app is for.

    # Whether the app is for another platform than the computer's.
    def cross?
      computer != target
    end

    # Raises Fledge::Error with every reason, one a line, that shows before
    # a download why +app+'s build with +options+ can't be made for the
    # target. +sign_command+ is FLEDGE_SIGN_COMMAND's value, or +nil+. The
    # block raises Fledge::Error for what the lockfile rules out, which is
    # listed with the rest. A plain build passes unasked.
    def check(app, options, sign_command:)
      return unless cross?

      problems = [unsupported, *option_problems(options, sign_command), *config_problems(app.config)].compact
      begin
        yield
      rescue Error => e
        problems << e.message
      end
      raise Error, problems.join("\n") unless problems.empty?
    end

    # What compiles the app's gems: +native+, a Fledge::NativeBuild, for
    # the computer's platform, and for another, a Compiler that refuses.
    def compiler(native)
      cross? ? Compiler.new(target) : native
    end

    # Whether the build writes the installers fledge.kdl's +installers+
    # asks for.
    def installers?
      !cross?
    end

    # The line that names the installers +app+ would have and this build
    # leaves out, or +nil+ when it leaves out none.
    def left_out(app)
      return unless cross?

      formats = Installers.formats(app, target)
      return if formats.empty?

      noun = (formats.size == 1) ? "installer" : "installers"
      "Left out the #{formats.join(' and ')} #{noun}, which fledge build writes for #{target} only on #{a_computer}."
    end

    private def a_computer
      "an #{target} computer"
    end

    private def unsupported
      return unless computer.windows? || target.os == "darwin"

      "fledge build can't build for #{target} on #{computer} yet. It builds for x64-mingw-ucrt and aarch64-mingw-ucrt, " \
        "and the four Linux platforms, on macOS and Linux, and every platform on a computer of that platform."
    end

    private def option_problems(options, sign_command)
      [
        (if options.from
           "--from builds only for the computer it runs on, since an app keeps the runtime and gems it was built with. " \
             "Take out --from, or --target."
        end),
        *(target.windows? ? windows_signing_problems(options) : [linux_signing_problem(options)]),
        (unsigned_from_the_environment if sign_command && !options.sign && !options.sign_command),
      ]
    end

    private def windows_signing_problems(options)
      [
        (windows_signer("--sign signs a Windows app with a tool") if options.sign),
        (windows_signer("--sign-command signs a Windows app with a command") if options.sign_command),
        (Signing::NOT_APPLE if options.notarize),
      ]
    end

    private def linux_signing_problem(options)
      Signing.for(target, options.sign, command: options.sign_command, notarize: options.notarize)
      nil
    rescue Error => e
      e.message
    end

    private def windows_signer(what)
      "#{what} fledge build runs only on Windows. Build without it, or build on a Windows computer."
    end

    private def unsigned_from_the_environment
      unless target.windows?
        return "FLEDGE_SIGN_COMMAND is set, and a Linux app carries no signature for its system to check, so the command " \
          "would sign nothing. Unset it to build the app."
      end

      "FLEDGE_SIGN_COMMAND is set, and fledge build runs it only on Windows, so the app would go unsigned. " \
        "Unset it to build an unsigned app, or build on a Windows computer."
    end

    private def config_problems(config)
      [
        (if config.build_tools
           "#{Config::FILE}'s build-tools puts Fledge and its compiled gems, as this computer has them, in the app, which " \
             "#{target} can't run. Take build-tools out, or build on #{a_computer}."
        end),
        (if target.windows? && config.visual_c_runtime == "local"
           "#{Config::FILE}'s #{Config::AdditionalLicenseObligations.block('visual-c-runtime')} copies Microsoft's DLLs from the " \
             "computer that builds, and only Windows has them. Write windows { visual-c-runtime central } in their place, or " \
             "build on a Windows computer."
        end),
      ]
    end

    # Takes a Fledge::NativeBuild's place in a build for another platform,
    # where no Ruby of the target's runs: it hands back gems that need
    # nothing compiled, and refuses the rest.
    class Compiler < Data.define(:platform)
      ##
      # :attr_reader: platform
      # The Fledge::Platform the app is for.

      # +packages+ as they are. Raises Fledge::GemError naming every gem
      # that has an extension, or holds compiled files in the format the
      # platform loads.
      def call(packages, build_args:)
        problems = packages.filter_map { |gem, package| (why = problem(package)) && [gem, why] } # : Array[[locked_gem, String]]
        return packages if problems.empty?

        lines = problems.map { |gem, why| "  #{gem} #{why}" }
        raise GemError.new("#{platform} apps with these gems can't be built on this computer:\n#{lines.join("\n")}\n" \
          "Build the app on an #{platform} computer.", gems: problems.map { |gem, _| gem.name })
      end

      private def problem(package)
        if package.extensions?
          "has an extension to compile, and fledge build compiles only for the computer it runs on."
        elsif package.gem_files.each_value.any? { |content| Binary.format_of(content.byteslice(0, 8).to_s) == Binary::LOADED_BY.fetch(platform.os) }
          "holds compiled files for #{platform.windows? ? 'Windows' : 'Linux'}, which fledge build can't check yet on another system."
        end
      end
    end
  end
end
