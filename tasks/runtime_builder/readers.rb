# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

class RuntimeBuilder
  # The tools that show which protections a built program has
  # (RuntimeBuilder::Hardening), by the format each reads, and what to
  # install when one is missing.
  #
  #   RuntimeBuilder::Readers.local("linux").commands # => { elf: "objdump" }
  class Readers < Data.define(:commands, :install)
    # This computer's tools, on the operating system +os+
    # (Fledge::Platform#os).
    def self.local(os)
      case os
      when "darwin"
        new(commands: { elf: "objdump", macho: "objdump" },
          install: "Install Xcode's command line tools (xcode-select --install), whose objdump reads compiled files.")
      when "linux", "linux-musl"
        new(commands: { elf: "objdump" },
          install: "Install binutils, whose objdump reads compiled files (sudo apt install binutils, sudo dnf install binutils).")
      else
        new(commands: {}, install: "Set FLEDGE_LLVM to the bin folder of an LLVM.")
      end
    end

    # LLVM's tools in the folder +bin+.
    def self.llvm(bin)
      objdump = File.join(bin, "llvm-objdump")
      new(commands: { elf: objdump, macho: objdump, pe: File.join(bin, "llvm-readobj") },
        install: "#{bin} needs LLVM's llvm-objdump and llvm-readobj, as the llvm-mingw runtime/sources.yml pins has them.")
    end

    # LLVM's in the folder FLEDGE_LLVM names, or else this computer's own.
    def self.default(env = ENV)
      llvm = env.fetch("FLEDGE_LLVM", "")
      return llvm(llvm) unless llvm.empty?

      os = if Gem.win_platform? then "windows"
      elsif RUBY_PLATFORM.include?("darwin") then "darwin"
      else "linux"
      end
      local(os)
    end
  end
end
