# frozen_string_literal: true

require "fileutils"
require_relative "../command"

module Fledge
  class NativeBuild
    # The tools of a build for another platform on a Windows computer
    # (CrossTools), as copies in a +folder+ of one program, for the platform
    # that GCC calls +triple+. Each starts a command, an Array of its words, as
    # ToolScripts has a script do, and takes the same questions. +llvm_mingw+
    # (Fledge::LlvmMingw) compiles the program from DRIVER, once every tool is
    # known (#finish).
    class ToolPrograms # :nodoc:
      DRIVER = File.join(File.dirname(__FILE__), "tool_driver.c")

      def initialize(folder, triple:, llvm_mingw:)
        @folder = folder
        @triple = triple
        @llvm_mingw = llvm_mingw
        @tools = [] # : Array[[String, String]]
      end

      # A compiler (ToolScripts#compiler).
      def compiler(names, command, libraries: "", unwanted: "")
        add(names + after_triple(names), "COMPILER", command_line(command), libraries.tr("/", "\\"), unwanted)
      end

      # A tool (ToolScripts#tool).
      def tool(names, command)
        add(names + after_triple(names), "PLAIN", command_line(command), "", "")
      end

      # A tool with the name after the triple alone (ToolScripts#linking_tool).
      def linking_tool(name, command)
        add(after_triple([name]), "PLAIN", command_line(command), "", "")
      end

      # What Cargo starts in rustc's place (ToolScripts#rustc).
      def rustc(name, target:, options:)
        add([name], "RUSTC", "", " --target #{target} ", " #{options.join(' ')}")
        File.join(@folder, "#{name}.exe")
      end

      # Compiles and copies the program.
      def finish
        File.write(File.join(@folder, "tools.h"), <<~C)
          #define TRIPLE #{literal(@triple)}
          static const struct tool TOOLS[] = {
          #{@tools.map { |name, rest| "    {#{literal(name)}, #{rest}}," }.join("\n")}
          };
        C
        driver = File.join(@folder, "driver.exe")
        Command.run(@llvm_mingw.program("clang"), "-municode", "-O2", "-s", "-I", @folder, DRIVER, "-o", driver, install: "It is llvm-mingw's.")
        @tools.each { |name, _| FileUtils.cp(driver, File.join(@folder, "#{name}.exe")) }
      end

      private def add(names, kind, *texts)
        rest = [kind, *texts.map { |text| literal(text) }].join(", ")
        names.each { |name| @tools << [name, rest] }
      end

      private def after_triple(names)
        names.map { |name| "#{@triple}-#{name}" }
      end

      # +command+ as Windows starts it: its program by a path with Windows'
      # separators, and each word in quotation marks, which no path there has.
      private def command_line(command)
        program, *arguments = command
        [program.to_s.tr("/", "\\"), *arguments].map { |word| "\"#{word}\"" }.join(" ")
      end

      # +text+ as a wide string of C's.
      private def literal(text)
        "L\"#{text.gsub(/["\\]/) { |character| "\\#{character}" }}\""
      end
    end
  end
end
