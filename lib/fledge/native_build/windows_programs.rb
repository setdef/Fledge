# frozen_string_literal: true

require "fileutils"
require_relative "../command"

module Fledge
  class NativeBuild
    # The tools of a build for Windows on a Windows computer with the other
    # processor (WindowsTools): one program under each tool's name in a
    # +folder+, which starts the program of +llvm_mingw+
    # (Fledge::LlvmMingw) that its own name asks for, for the platform that
    # GCC calls +triple+. +llvm_mingw+ compiles it from DRIVER.
    class WindowsPrograms # :nodoc:
      DRIVER = File.join(File.dirname(__FILE__), "windows_driver.c")

      def initialize(folder, llvm_mingw:, triple:)
        @folder = folder
        @llvm_mingw = llvm_mingw
        @triple = triple
      end

      # Compiles and copies it. +dlls+ is the folder of the DLLs an app
      # contains. A build runs CMake as it is, since it writes Makefiles for
      # MSYS2 there.
      def write(dlls:, cmake:)
        driver = File.join(@folder, "driver.exe")
        settings = { "FOLDER" => File.join(@llvm_mingw.folder, "bin"), "TRIPLE" => @triple, "DLLS" => dlls }
        Command.run(@llvm_mingw.program("clang"), "-municode", "-O2", "-s", *settings.map { |name, value| "-D#{name}=#{literal(value)}" }, DRIVER, "-o", driver,
          install: "It is llvm-mingw's.")
        names.each { |name| FileUtils.cp(driver, File.join(@folder, "#{name}.exe")) }
      end

      private def names
        plain = WindowsScripts::COMPILERS.values.flatten + WindowsScripts::TOOLS
        plain + WindowsScripts::TOOLS.map { |name| "llvm-#{name}" } + (plain + WindowsTools::LINKING).map { |name| "#{@triple}-#{name}" }
      end

      # +path+ as a wide string of C's, with Windows' separators.
      private def literal(path)
        "L\"#{path.tr('/', '\\').gsub('\\') { '\\\\' }}\""
      end
    end
  end
end
