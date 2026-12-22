# frozen_string_literal: true

module Fledge
  class Packages
    # The Ruby script a gem installs as a command, which starts one
    # program of the app folder with the words the command was given.
    # RubyGems runs a gem's executable as Ruby, so it can't be a shell
    # script, and it runs on the Ruby that +gem+ runs on, whatever its
    # version, so it uses nothing a later Ruby added.
    class RubyStarter
      # How the script becomes the app where the system has exec.
      REPLACE = "exec([program, program], *ARGV)\n"

      # Windows has no exec, so the script waits for the app, and Ctrl-C,
      # which reaches both, is the app's to act on. Ruby on Windows, the
      # app's too, expands a wildcard in any word of its command line that
      # isn't in single quotes (win32/win32.c, w32_cmdvector), and spawn
      # with an argument list adds none, so the script writes the command
      # line. Each word is in single quotes, where Ruby reads every
      # character as itself, but for its single quotes and backslashes: a
      # single quote can't be in single quotes, and Ruby reads a backslash
      # before a closing one as its escape when it decides whether to run
      # cmd.exe, so both go in double quotes, backslashes doubled. An
      # empty '' between parts keeps two double quotes from meeting, which
      # Ruby would read as one. A part ends after each %, so that Ruby
      # takes no %NAME% for cmd.exe to expand.
      WAIT = <<~'RUBY'
        words = ARGV.map do |word|
          parts = word.scan(/\\+|'+|[^\\'%]*%|[^\\'%]+/).map do |part|
            case part[0]
            when "\\" then "\"#{part * 2}\""
            when "'" then "\"#{part}\""
            else "'#{part}'"
            end
          end
          parts.empty? ? "''" : parts.join("''")
        end
        pid = spawn(["\"#{program}\"", *words].join(" "))
        trap(:INT) {}
        exit(Process.wait2(pid)[1].exitstatus || 1)
      RUBY

      # The script that starts +program+ of the app folder at +folder+, a
      # path from the script's folder, on +platform+.
      def initialize(program, platform, folder)
        @program = program
        @platform = platform
        @folder = folder
      end

      # The script's text.
      def source
        path = "#{@folder}/#{@platform.executable(@program.name)}"
        "#!/usr/bin/env ruby\n# Written by fledge build: starts #{@program.name} with the words it was given.\n" \
          "program = File.expand_path(#{path.dump}, __dir__)\n#{@platform.windows? ? WAIT : REPLACE}"
      end
    end
  end
end
