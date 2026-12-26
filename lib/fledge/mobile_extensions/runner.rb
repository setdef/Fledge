# frozen_string_literal: true

require "open3"
require_relative "../command"
require_relative "../error"
require_relative "../native_build"

module Fledge
  class MobileExtensions
    # Runs the commands of a phone's extension build: each tool's output
    # goes to the log, line by line, after a line that says what runs,
    # and a tool that fails, or cannot start, raises Fledge::Error.
    #
    # On a Windows computer with no +sh+, a failure also says what needs
    # one and what to install: the NDK's +make+ runs a recipe without a
    # shell only when it is a plain program and arguments. A failure over a
    # function that iOS doesn't have names it, since the compiler's line is
    # among hundreds.
    #
    # It also knows the environment every such command starts from: the
    # developer's own, less the variables of this computer's toolchain
    # (FOREIGN, and NativeBuild::SCRUBBED), which must not reach a cross
    # compile.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   runner = Fledge::MobileExtensions::Runner.new(log: $stderr, env: ENV, host: Fledge::Platform.local)
    #   runner.call(runner.clean_env, "make", "static", what: "compiling adder's extension", chdir: folder)
    #--
    # SPDX-SnippetEnd
    #++
    class Runner
      # What a failed build of a Windows computer with no shell says
      # besides.
      NO_SHELL = "This computer has no sh on its PATH. A build that runs a shell command needs one, as does a build in a " \
        "folder with a space in its name. Install Git for Windows or MSYS2, add its usr\\bin folder to PATH, and build again."

      # Clang's words for a call that iOS's headers mark as unavailable.
      UNAVAILABLE = /error: '([^']+)' is unavailable: (?:not available on|obsoleted in) iOS/

      # Creates the runner.
      #
      # [log] Where the tools' output goes, such as <tt>$stderr</tt>.
      # [env] The developer's environment, which the commands start from.
      # [host] The Fledge::Platform of this computer.
      def initialize(log:, env:, host:)
        @log = log
        @env = env
        @host = host
      end

      # The variables to remove from the developer's environment for a
      # command of the build, each mapped to +nil+.
      def clean_env
        scrubbed = @env.to_h.keys.grep(NativeBuild::SCRUBBED) + FOREIGN
        scrubbed.to_h { |name| [name, nil] } # : Hash[String, String?]
      end

      # Runs +command+ with +env+ in +chdir+ (default: the current folder),
      # first logging +what+, and raises Fledge::Error, naming +what+, when
      # it fails, or naming the tool when it cannot be run.
      def call(env, *command, what:, chdir: nil)
        @log.puts "#{what[0]&.upcase}#{what[1..]}"
        lacking = [] # : Array[String]
        status = Open3.popen2e(env, *command, chdir: chdir || Dir.pwd) do |_, output, thread|
          output.each_line do |line|
            @log.puts line
            lacking << Regexp.last_match(1).to_s if line.scrub =~ UNAVAILABLE
          end
          thread.value
        end
        raise Error, failed(env, what, lacking.uniq) unless status.success?
      rescue SystemCallError => e
        raise Command.missing(command, e)
      end

      # What says that the command +what+ describes failed, in +env+, where a
      # compiler named the functions +lacking+ that iOS doesn't have.
      private def failed(env, what, lacking)
        ["#{what} failed; the tools' output is above", (NO_SHELL if @host.windows? && !shell?(env)), (unavailable(lacking) unless lacking.empty?)].compact.join("\n")
      end

      # What says that iOS has none of the functions +names+, and what to do.
      private def unavailable(names)
        *most, last = names
        "It calls #{[*(most.join(', ') unless most.empty?), last].join(' and ')}, which iOS doesn't have. If the gem has a build option that " \
          "leaves that code out, set it with fledge bundle config set --local build.GEM, and run this again. Otherwise leave the gem " \
          "out of the app's ios build, with platforms: in the Gemfile, or ask its author to support iOS."
      end

      # Whether a command run in +env+ finds a shell.
      private def shell?(env)
        path = env.fetch("PATH") { @env.to_h["PATH"] }.to_s
        path.split(File::PATH_SEPARATOR).any? { |folder| File.file?(File.join(folder, "sh.exe")) }
      end
    end
  end
end
