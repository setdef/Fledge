# frozen_string_literal: true

require "shellwords"

module Fledge
  class NativeBuild
    # The C compiler and +make+ that compiling a gem's extension takes from
    # the computer, asked for after a build fails.
    #
    # A compile fails for many reasons, and on a computer with no compiler
    # the one thing said of it is a line of mkmf's far above the end, which
    # a developer who doesn't know that a gem has C in it has no reason to
    # look for. So after a failure, each tool is run for its version: a
    # test that holds however the tool is absent, down to macOS's stand-in
    # for a compiler that isn't installed, which is a program that fails.
    #
    # NativeBuild::SCRIPT contains this file, so that the runtime's Ruby
    # asks with the compiler its RbConfig names and the PATH the build had.
    module Toolchain
      # What of the C +compiler+ and +make+, each a command as a shell
      # would read it, doesn't run here, as a message names it.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::NativeBuild::Toolchain.missing(compiler: "gcc", make: "make") # => ["C compiler (gcc)", "make"]
      #--
      # SPDX-SnippetEnd
      #++
      def self.missing(compiler:, make:)
        { "C compiler (#{compiler})" => compiler, make => make }.reject { |_, command| runs?(command) }.keys
      end

      # What to say after a build for +platform+ failed on a computer that
      # lacks +missing+ (#missing), and how to get it there, or +nil+ when
      # it lacks nothing.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   platform = Fledge::Platform.find("arm64-darwin")
      #   Fledge::NativeBuild::Toolchain.advice(["make"], platform) # => "This computer has no make, which ..."
      #--
      # SPDX-SnippetEnd
      #++
      def self.advice(missing, platform)
        return if missing.empty?

        "This computer has no #{missing.join(' and no ')}, which compiling a gem's extension needs. #{install(platform)}"
      end

      # How to get a C compiler and +make+ on a computer of +platform+.
      private_class_method def self.install(platform)
        case platform.os
        when "darwin" then "Install Xcode's command line tools, which have both, with xcode-select --install, then build again."
        when "windows"
          "Install MSYS2 from https://msys2.org/, run pacman -S make #{Msys2::ENVIRONMENTS.fetch(platform.name).fetch(:package_prefix)}-toolchain " \
            "in its shell, then build again. With RubyInstaller's Ruby, ridk install does both."
        else
          command = platform.musl? ? "apk add build-base on Alpine" : "apt-get install build-essential on Debian and Ubuntu, or dnf install gcc make on Fedora"
          "Install your distribution's C compiler and make, such as with #{command}, then build again."
        end
      end

      private_class_method def self.runs?(command)
        system(*command.shellsplit, "--version", out: File::NULL, err: File::NULL) == true
      end
    end
  end
end
