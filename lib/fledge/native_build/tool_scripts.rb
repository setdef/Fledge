# frozen_string_literal: true

require "fileutils"
require "shellwords"

module Fledge
  class NativeBuild
    # The tools of a build for another platform on macOS or Linux
    # (CrossTools), as shell scripts in a +folder+, for the platform that GCC
    # calls +triple+. Each starts a command, an Array of its words, with what
    # the script is given after them.
    class ToolScripts # :nodoc:
      # The script that each compiler is.
      DRIVER = File.join(File.dirname(__FILE__), "compiler_driver.sh")

      def initialize(folder, triple:)
        @folder = folder
        @triple = triple
      end

      # Writes a compiler that starts +command+ under each of +names+, alone
      # and after the triple. A link of its searches +libraries+, a folder,
      # last, when there is one, and it passes over the option +unwanted+.
      def compiler(names, command, libraries: "", unwanted: "")
        settings = { "TRIPLE" => @triple, "LIBRARIES" => libraries, "UNWANTED" => unwanted, "SEPARATOR" => File::PATH_SEPARATOR }
        text = settings.map { |key, value| "#{key}=#{value.shellescape}\n" }.join
        script(names + after_triple(names), "#{text}start() { exec #{command.shelljoin} \"$@\"; }\n#{File.read(DRIVER)}")
      end

      # Writes a tool that starts +command+ under each of +names+, alone and
      # after the triple.
      def tool(names, command)
        script(names + after_triple(names), start(command))
      end

      # Writes a tool that starts +command+ under +name+ after the triple
      # alone.
      def linking_tool(name, command)
        script(after_triple([name]), start(command))
      end

      # Writes a program that Cargo starts in rustc's place (RUSTC_WRAPPER) under
      # +name+, which adds +options+ when rustc compiles for +target+, and
      # returns its path.
      def rustc(name, target:, options:)
        script([name], <<~SH)
          case " $* " in
          *" --target #{target} "*) set -- "$@" #{options.shelljoin} ;;
          esac
          exec "$@"
        SH
        File.join(@folder, name)
      end

      # Does nothing: each script is there once it is written.
      def finish
        nil
      end

      # Writes +text+, a shell script, as a program under each of +names+.
      def script(names, text)
        paths = names.map { |name| File.join(@folder, name) }
        paths.each { |path| File.write(path, "#!/bin/sh\n#{text}") }
        FileUtils.chmod(0o755, paths)
      end

      private def start(command)
        "exec #{command.shelljoin} \"$@\"\n"
      end

      private def after_triple(names)
        names.map { |name| "#{@triple}-#{name}" }
      end
    end
  end
end
