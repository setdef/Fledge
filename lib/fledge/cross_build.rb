# frozen_string_literal: true

require_relative "app_image"
require_relative "config"
require_relative "error"
require_relative "installers"
require_relative "mac_bundle"
require_relative "makensis"
require_relative "rcodesign"
require_relative "vendored_gems"

module Fledge
  # A build on one Fledge::Platform, +computer+, of an app for another or
  # the same, +target+. When they differ, the build does what copying files
  # does, compiles gems for a target whose compilers run elsewhere, seals a
  # Mac app's bundle with rcodesign, writes the installers that any computer
  # can (ANYWHERE), and does nothing else that takes the target's tools: this
  # class holds what differs, so that the rest of a build is given the target and never asks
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
  #   build.cross? # => true
  #--
  # SPDX-SnippetEnd
  #++
  class CrossBuild < Data.define(:computer, :target, :env)
    # The installers fledge build writes on every computer, whatever
    # system they are for.
    ANYWHERE = %w[deb msix nsis rpm].freeze

    # What mksquashfs, which writes an AppImage, comes from.
    NO_MKSQUASHFS = "which takes mksquashfs 4.4 or newer, from squashfs-tools, such as with brew install squashfs or " \
      "sudo apt install squashfs-tools, and this computer has none"

    ##
    # :attr_reader: computer
    # The Fledge::Platform of the computer that builds.

    ##
    # :attr_reader: target
    # The Fledge::Platform the app is for.

    ##
    # :attr_reader: env
    # The environment whose PATH says which tools the computer has.

    def initialize(computer:, target:, env: ENV)
      super
    end

    # Whether the app is for another platform than the computer's.
    def cross?
      computer != target
    end

    # The Fledge::Disk that says which files of the app are executable or
    # links (Target#disk).
    def disk
      system.disk
    end

    # Raises Fledge::Error with every reason, one a line, that shows before
    # a download why +app+'s build with +options+ can't be made for the
    # target. +sign_command+ is FLEDGE_SIGN_COMMAND's value, or +nil+. The
    # block raises Fledge::Error for what the lockfile rules out, which is
    # listed with the rest. A plain build passes unasked.
    def check(app, options, sign_command:)
      return unless cross?

      problems = [*option_problems(options, sign_command), *config_problems(app.config), installer_problem(app)].compact
      begin
        yield
      rescue Error => e
        problems << e.message
      end
      raise Error, problems.join("\n") unless problems.empty?
    end

    # What compiles the app's gems: +build+, a Fledge::NativeBuild for the
    # target, by way of a Compiler when that isn't the computer's platform.
    # Each first takes the gems that the project keeps compiled from +kept+
    # (VendoredGems::Desktop).
    def compiler(build, kept: VendoredGems::Desktop::None.new)
      cross? ? Compiler.new(system, kept, build) : VendoredGems::Compiler.new(kept, build)
    end

    # What seals +app+'s bundle ad hoc, for an app that has one: codesign
    # on a Mac, and elsewhere the Fledge::Rcodesign it fetches through
    # +runtimes+ into +work+. Raises Fledge::Error when that can't be had.
    def seal(app, runtimes:, work:)
      return MacBundle::Codesign unless computer.os != "darwin" && target.os == "darwin" && app.main.identity.windowed?

      Rcodesign.fetch(computer, runtimes:, work:)
    end

    # Which of the installers +app+ gets for the target (Installers.formats)
    # the build writes.
    def installers(app)
      Installers.formats(app, target).reject { |format| obstacle(format) }
    end

    # The path of the makensis that writes +app+'s setup program, for a build
    # that writes one on a computer that isn't Windows', fetched through
    # +runtimes+ into +work+, or +nil+ for any other. Raises Fledge::Error
    # when that can't be had.
    def makensis(app, runtimes:, work:)
      Makensis.fetch(computer, runtimes:, work:) if installers(app).include?("nsis") && !computer.windows?
    end

    # The line that names the default installers +app+ would have and this
    # build leaves out, or +nil+ when it leaves out none. A listed one
    # stops the build instead (#check).
    def left_out(app)
      lines = unwritten(app).map { |format, why| "Left out the #{format} installer, #{why}." }
      lines.join(" ") unless lines.empty?
    end

    # What the developer is told of the signature of +app+ when this build
    # gave it another than its own system would, or none, or +nil+. +signed+
    # is whether the developer's identity or command signed it.
    def signature(app, signed:)
      system.signature(app, installers(app)) if cross? && !signed
    end

    private def system
      Target.for(target, host: computer)
    end

    # The installers +app+ would have that this computer can't write, each
    # with why.
    private def unwritten(app)
      Installers.formats(app, target).filter_map { |format| (why = obstacle(format)) && [format, why] }
    end

    # Why this computer can't write the +format+ installer, or +nil+.
    private def obstacle(format)
      return if !cross? || ANYWHERE.include?(format)
      return "which fledge build writes for #{target} only on #{system.computer}" unless format == "appimage"
      return "which fledge build writes for #{target} only on macOS or Linux" if computer.windows?

      NO_MKSQUASHFS unless AppImage.mksquashfs?(env)
    end

    # A project that lists an installer has asked for it, so a build that
    # can't write it stops, where one of the defaults is left out.
    private def installer_problem(app)
      return unless app.config.installers

      problems = unwritten(app).uniq.map do |format, why|
        remedy = (why == NO_MKSQUASHFS) ? "Install it" : "Build there"
        "#{Config::FILE}'s installers has #{format}, #{why}. #{remedy}, or take #{format} out of installers."
      end
      problems.join("\n") unless problems.empty?
    end

    private def option_problems(options, sign_command)
      [
        (if options.from
           "--from builds only for the computer it runs on, since an app keeps the runtime and gems it was built with. " \
             "Take out --from, or --target."
        end),
        *system.signing_problems(options),
        (system.environment_problem if sign_command && !options.sign && !options.sign_command),
      ]
    end

    private def config_problems(config)
      [
        (if config.build_tools
           "#{Config::FILE}'s build-tools puts Fledge and its compiled gems, as this computer has them, in the app, which " \
             "#{target} can't run. Take build-tools out, or build on #{system.computer}."
        end),
        *system.config_problems(config),
      ]
    end

    # Takes a Fledge::NativeBuild's place in a build for another platform:
    # it hands back gems that need nothing compiled, those the project keeps
    # compiled among them, refuses, all at once and before anything compiles,
    # those that can't be compiled there from this computer, and has the
    # +build+ compile the rest.
    class Compiler < Data.define(:system, :kept, :build)
      ##
      # :attr_reader: system
      # The CrossBuild::Target of the platform the app is for.

      ##
      # :attr_reader: kept
      # The VendoredGems::Desktop that holds the project's compiled gems.

      ##
      # :attr_reader: build
      # The Fledge::NativeBuild that compiles for that platform.

      # The Fledge::Platform the app is for.
      def platform
        system.platform
      end

      # +packages+, each that has an extension compiled, now or earlier
      # (Fledge::NativeBuild#call). Raises Fledge::GemError naming every gem
      # that can't be in the app, or the one that didn't compile, with what
      # is left to do.
      def call(packages, build_args:)
        packages = packages.merge(kept.compiled(packages, build_args:))
        problems = packages.filter_map do |gem, package|
          (why = system.package_problem(package, reason: kept.reason(gem), args: build_args.fetch(gem.name, []))) && [gem, why]
        end # : Array[[locked_gem, String]]
        refuse(problems) unless problems.empty?

        begin
          build.call(packages, build_args:)
        rescue GemError => e
          raise GemError.new("#{e.message}\n#{system.remedy}", gems: e.gems)
        end
      end

      private def refuse(problems)
        lines = problems.map { |gem, why| "  #{gem} #{why}" }
        raise GemError.new("#{platform} apps with these gems can't be built on this computer:\n#{lines.join("\n")}\n#{system.remedy}",
          gems: problems.map { |gem, _| gem.name })
      end
    end
  end
end

require_relative "cross_build/target"
