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
      # Which of the C +compiler+ and +make+, each a command as a shell
      # would read it, don't run here: the command of each, by which it is.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::NativeBuild::Toolchain.missing(compiler: "gcc", make: "make") # => { "compiler" => "gcc", "make" => "make" }
      #--
      # SPDX-SnippetEnd
      #++
      def self.missing(compiler:, make:)
        { "compiler" => compiler, "make" => make }.reject { |_, command| runs?(command) }
      end

      # What to say after a build for +platform+, macOS or a Linux, failed on a
      # computer that lacks +missing+ (#missing), and how to get it there, or
      # +nil+ when it lacks nothing. On Windows, MSYS2 has both
      # (Msys2Toolchain#advice).
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   platform = Fledge::Platform.find("arm64-darwin")
      #   Fledge::NativeBuild::Toolchain.advice({ "make" => "make" }, platform) # => "This computer has no make, which ..."
      #--
      # SPDX-SnippetEnd
      #++
      def self.advice(missing, platform)
        return if missing.empty?

        "#{lack(missing)} #{install(platform)}"
      end

      # That this computer lacks +missing+ (#missing), for a person.
      def self.lack(missing)
        names = missing.map { |tool, command| (tool == "compiler") ? "C compiler (#{command})" : command }
        "This computer has no #{names.join(' and no ')}, which compiling a gem's extension needs."
      end

      # How to get a C compiler and +make+ on a computer of +platform+.
      private_class_method def self.install(platform)
        case platform.os
        when "darwin" then "Install Xcode's command line tools, which have both, with xcode-select --install, then build again."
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
