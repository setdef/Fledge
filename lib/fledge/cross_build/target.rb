# frozen_string_literal: true

require_relative "../config"
require_relative "../disk"
require_relative "../llvm_mingw"
require_relative "../mobile_extensions/rust"
require_relative "../native_build/cross_tools"
require_relative "../signing"

module Fledge
  class CrossBuild
    # What a build on another computer can't do for an app of a
    # platform's system, and what to do then: a subclass for each system
    # answers what differs.
    class Target # :nodoc:
      attr_reader :platform

      # The Target of +platform+'s system, for a build on the computer of
      # the platform +host+.
      def self.for(platform, host:)
        case platform.os
        when "windows" then Windows.new(platform, host:)
        when "darwin" then Mac.new(platform, host:)
        else Linux.new(platform, host:)
        end
      end

      def initialize(platform, host:)
        @platform = platform
        @host = host
      end

      # What a refusal calls a computer of the platform.
      def computer
        "an #{platform} computer"
      end

      # What the developer is told of the signature a build here gives
      # +app+ and its +installers+, or +nil+ when they need none to open.
      def signature(app, installers)
        nil
      end

      # The disk the build reads the app's files from: a Windows computer's
      # keeps neither an executable bit nor a link, which the app has.
      def disk
        @host.windows? ? Disk::FromGit.new : Disk.new
      end

      # Why FLEDGE_SIGN_COMMAND, when it is set, can't be left unused, or
      # +nil+ for an app it signs.
      def environment_problem
        nil
      end

      # Each reason +config+, the app's Fledge::Config, can't be built.
      def config_problems(config)
        [config_problem(config), (packages_problem if config.packages && !disk.keeps_links?)]
      end

      # Why +config+ asks for what the platform's system can't do here, or
      # +nil+.
      def config_problem(config)
        nil
      end

      # Why the gem in +package+, with its build options +args+, can't be in
      # the app, or +nil+. +reason+ says why none of the project's compiled
      # gems is of use for it (VendoredGems#reason), or is +nil+.
      def package_problem(package, reason: nil, args: [])
        "has an extension to compile, which fledge build does for #{platform} only on #{computer}." if package.extensions?
      end

      # What to do about gems that have a #package_problem.
      def remedy
        "Lock a build of each for #{platform} if it publishes one (fledge bundle lock --add-platform #{platform}), " \
          "or build the app on #{computer}."
      end

      # The gems whose presence among a gem's dependencies says how its
      # extension is built.
      RUST = "rb_sys"
      FFI_COMPILER = "ffi-compiler"

      # Why the gem in +package+, with its build options +args+, can't be
      # compiled for the platform here, or +nil+: llvm-mingw compiles what
      # mkmf, CMake, or a +configure+ script builds, and links what the
      # developer's Rust compiles.
      private def compiling_problem(package, args)
        return unless package.extensions?

        why = LlvmMingw.problem(@host)
        return "has an extension to compile. #{why}" if why

        language_problem(package) || option_problem(package, args)
      end

      private def language_problem(package)
        spec = package.spec
        needs = spec.runtime_dependencies.map(&:name)
        if needs.include?(RUST) || spec.extensions.any? { |path| File.basename(path) == "Cargo.toml" }
          MobileExtensions::Rust.lacking(NativeBuild::CrossTools::RUST.fetch(platform.name), env: {})
        elsif needs.include?(FFI_COMPILER)
          "has a library that ffi-compiler builds, which takes the ffi gem compiled for the computer that builds and for #{platform} both, " \
            "so fledge build compiles it only for the computer it runs on."
        end
      end

      # A path in a build option, such as <tt>--with-xml2-dir=/opt/xml2</tt>,
      # <tt>--with-ldflags=-L/opt/lib</tt>, or
      # <tt>--with-xml2-config=/usr/bin/xml2-config</tt>.
      PATH = %r{(?:=|-[IL]|[\s:;,])((?:/|[A-Za-z]:[/\\])[^\s:;,]*)}

      # Why +package+ can't be compiled here with its build options +args+:
      # one leads to a folder of this computer, or to a program, which tells of
      # its libraries, or +nil+.
      private def option_problem(package, args)
        option, path = args.flat_map { |arg| arg.scan(PATH).flatten.map { |found| [arg, found] } }.find { |_, found| File.exist?(found) }
        return unless path

        "has the build option #{option}, which leads to this computer's #{path}, and this computer's libraries can't load on #{platform}. " \
          "Take the option out of Bundler's settings to compile the gem without it (fledge bundle config unset build.#{package.spec.name})."
      end

      private def packages_problem
        "#{Config::FILE}'s packages are written from the app's folder, which keeps no symbolic link or executable file on " \
          "Windows, so this computer can't write them for #{platform}. Take packages out, or build on macOS or Linux."
      end
    end
  end
end

require_relative "linux"
require_relative "mac"
require_relative "windows"
