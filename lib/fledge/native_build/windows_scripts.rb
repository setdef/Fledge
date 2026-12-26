# frozen_string_literal: true

require "fileutils"
require "shellwords"

module Fledge
  class NativeBuild
    # The tools of a build for Windows on macOS or Linux (WindowsTools), as
    # shell scripts in a +folder+, which start the programs of +llvm_mingw+
    # (Fledge::LlvmMingw) for the platform that GCC calls +triple+.
    class WindowsScripts # :nodoc:
      # The script that each compiler is.
      DRIVER = File.join(File.dirname(__FILE__), "windows_driver.sh")

      # The names of the compilers, by llvm-mingw's.
      COMPILERS = { "clang" => %w[cc gcc clang], "clang++" => %w[c++ g++ clang++] }.freeze

      # The other tools, each of which llvm-mingw has after the triple.
      TOOLS = %w[ar ranlib windres strip nm objdump objcopy dlltool].freeze

      def initialize(folder, llvm_mingw:, triple:)
        @folder = folder
        @llvm_mingw = llvm_mingw
        @triple = triple
      end

      # Writes them. +dlls+ is the folder of the DLLs an app contains, and
      # +cmake+ this computer's CMake, or +nil+.
      def write(dlls:, cmake:)
        COMPILERS.each do |name, names|
          settings = { "COMPILER" => program(name), "TRIPLE" => @triple, "DLLS" => dlls, "SEPARATOR" => File::PATH_SEPARATOR }
          driver = settings.map { |key, value| "#{key}=#{value.shellescape}\n" }.join + File.read(DRIVER)
          script(names + names.map { |each| "#{@triple}-#{each}" }, driver)
        end
        TOOLS.each { |name| script([name, "llvm-#{name}", "#{@triple}-#{name}"], start(name)) }
        WindowsTools::LINKING.each { |name| script(["#{@triple}-#{name}"], start(name)) }
        script(["cmake"], cmake_driver(cmake)) if cmake
      end

      private def program(name)
        @llvm_mingw.program("#{@triple}-#{name}")
      end

      # Writes +text+ as a program under each of +names+.
      private def script(names, text)
        paths = names.map { |name| File.join(@folder, name) }
        paths.each { |path| File.write(path, "#!/bin/sh\n#{text}") }
        FileUtils.chmod(0o755, paths)
      end

      # What starts llvm-mingw's tool +name+ for the platform.
      private def start(name)
        "exec #{program(name).shellescape} \"$@\"\n"
      end

      # CMake with the Makefiles of this computer's +make+ in place of the
      # ones a gem asks for on Windows, where MSYS2's +make+ runs.
      private def cmake_driver(cmake)
        <<~SH
          for word; do
            shift
            [ "$word" = "MSYS Makefiles" ] && word="Unix Makefiles"
            set -- "$@" "$word"
          done
          exec #{cmake.shellescape} "$@"
        SH
      end
    end
  end
end
