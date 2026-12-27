# frozen_string_literal: true

require "json"

module Fledge
  class Packages
    # The Python module a wheel for Windows runs its commands with, since
    # pip writes a program for a command only from a function of Python's
    # (an entry point). Windows has no exec, so the function waits for the
    # app, and returns its status. A function that can't start it exits with
    # 127 when the app isn't there, and else with 126, as env does (POSIX).
    class PythonStarter
      # The command line, written as RubyStarter::WAIT writes it and for its
      # reasons: the app's Ruby expands a wildcard in a word that isn't in
      # single quotes.
      FUNCTIONS = <<~'PYTHON'

        def _quoted(word):
            parts = []
            for part in re.findall(r"\\+|'+|[^\\'%]*%|[^\\'%]+", word):
                if part[0] == "\\":
                    parts.append('"' + part * 2 + '"')
                elif part[0] == "'":
                    parts.append('"' + part + '"')
                else:
                    parts.append("'" + part + "'")
            return "''".join(parts) or "''"


        def _run(name):
            program = os.path.join(os.path.dirname(os.path.abspath(__file__)), "libexec", name)
            words = [_quoted(word) for word in sys.argv[1:]]
            try:
                process = subprocess.Popen(" ".join(['"' + program + '"'] + words))
            except OSError as error:
                found = os.path.exists(program)
                problem = "can't start the app: %s (%s)" % (program, error.strerror) if found else "the app isn't there: " + program
                print("%s: %s. Install it again." % (os.path.splitext(name)[0], problem), file=sys.stderr)
                sys.exit(126 if found else 127)
            # Ctrl-C reaches both processes, and is the app's to act on.
            signal.signal(signal.SIGINT, signal.SIG_IGN)
            status = process.wait()
            # Python takes an exit status as a signed 32-bit number.
            sys.exit(status - (1 << 32) if status >= 1 << 31 else status)
      PYTHON

      # The module that runs +programs+, each the name of a file in the app
      # folder.
      def initialize(programs)
        @programs = programs
      end

      # The function of the module that runs the program at +index+.
      def function(index)
        "run_#{index}"
      end

      # The module's text.
      def source
        entries = @programs.each_with_index.map { |name, index| "\n\ndef #{function(index)}():\n    _run(#{JSON.generate(name)})\n" }
        "# Written by fledge build: starts the app with the words a command was given.\n" \
          "import os\nimport re\nimport signal\nimport subprocess\nimport sys\n#{FUNCTIONS}#{entries.join}"
      end
    end
  end
end
