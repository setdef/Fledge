# frozen_string_literal: true

require_relative "version"
require_relative "cli/build"
require_relative "cli/bundle_command"
require_relative "cli/command_line"
require_relative "cli/phone/run"
require_relative "cli/vendor"
require_relative "mobile_platform"

module Fledge
  # Runs the +fledge+ command line.
  #
  # A command-line tool answers <tt>--help</tt> and <tt>--version</tt>,
  # hands each command what its arguments ask for, and turns every
  # mistake into a message and an exit status, never a backtrace. GNU's
  # and the BSDs' conventions tell the two kinds of mistake apart: a usage
  # error prints a short usage to standard error and exits with status 2,
  # and a failed operation exits with status 1.
  #
  # Fledge::CLI::CommandLine reads the line by the usage spec, and this
  # class runs what it asks for. It writes to the streams you give it and
  # returns an exit status instead of exiting, so a test can run it with
  # StringIO. Only fledge bundle doesn't return: Bundler takes over the
  # process (Fledge::CLI::BundleCommand).
  #
  # Use it to run +fledge+ from its executable, or from a test or another
  # tool. Add a command in the spec, and what runs it in COMMANDS or
  # HANDOFFS.
  #
  # === Examples
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   # exe/fledge:
  #   exit Fledge::CLI.new.call(ARGV)
  #
  #   # A test, through real streams:
  #   out = StringIO.new
  #   err = StringIO.new
  #   cli = Fledge::CLI.new(out:, err:)
  #   cli.call(["--version"]) # => 0
  #   out.string              # => "fledge 0.0.0\n"
  #   cli.call(["frobnicate"]) # => 2
  #   err.string.lines.first # => "fledge: 'frobnicate' is not a fledge command\n"
  #--
  # SPDX-SnippetEnd
  #++
  class CLI
    # What runs each command of the spec that runs something, by the words
    # that name it. Each is called with what the line's flags and argument
    # take and the streams, and returns an exit status.
    COMMANDS = {
      %w[build] => lambda do |values, out:, err:|
        Build.new(out:, err:).perform(Build::Options.of(values))
      end,
      %w[vendor] => -> (values, out:, err:) { Vendor.new(out:, err:).perform(Vendor::Options.of(values)) },
      %w[ios vendor] => lambda do |values, out:, err:|
        Vendor.new(out:, err:, phone: MobilePlatform.new(name: "ios")).perform(Vendor::Options.of(values))
      end,
      **MobilePlatform.names.to_h do |name|
        phone = MobilePlatform.new(name:)
        [[name, "project"], -> (values, out:, err:) { Build.new(out:, err:, phone:).perform(Build::Options.of(values)) }]
      end,
      **MobilePlatform.names.to_h do |name|
        phone = MobilePlatform.new(name:)
        [[name, "run"], -> (values, out:, err:) { Phone::Run.new(out:, err:, phone:).perform(Phone::Run::Options.of(values)) }]
      end,
    }.freeze

    # What runs each command of the spec that hands its words to another
    # program. Each is called with those words, and returns an exit status.
    HANDOFFS = {
      %w[bundle] => -> (words) { BundleCommand.new.call(words) },
    }.freeze

    # Creates a command line.
    #
    # [out] Where help, the version, and results go (default:
    #       <tt>$stdout</tt>).
    # [err] Where errors go (default: <tt>$stderr</tt>).
    # [commands] The command table (default: COMMANDS).
    # [handoffs] The table of commands that hand their words on (default:
    #            HANDOFFS).
    def initialize(out: $stdout, err: $stderr, commands: COMMANDS, handoffs: HANDOFFS)
      @out = out
      @err = err
      @commands = commands
      @handoffs = handoffs
      @command_line = CommandLine.new
    end

    # Runs +argv+ and returns the exit status: 0 for success, 1 when a
    # command fails, and 2 for a usage error. Leaves +argv+ unchanged.
    #
    # With no arguments it prints the short help to the error stream and
    # returns 2, since a bare +fledge+ asked for nothing, as clap's
    # +arg_required_else_help+ does.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::CLI.new.call(["--help"]) # => 0
    #--
    # SPDX-SnippetEnd
    #++
    def call(argv)
      return refuse(@command_line.help) if argv.empty?

      case (asked = @command_line.read(argv))
      in CommandLine::Help then succeed_with(asked.page)
      in CommandLine::Version then succeed_with("fledge #{VERSION}")
      in CommandLine::Invocation then run(asked)
      in CommandLine::Handoff then @handoffs.fetch(asked.command).call(asked.words)
      end
    rescue CommandLine::Mistake => e
      usage_error(e.message, e.path)
    end

    private def run(asked)
      @commands.fetch(asked.command).call(asked.values, out: @out, err: @err)
    rescue UsageError => e
      usage_error(e.message, asked.command)
    end

    private def succeed_with(text)
      @out.puts text
      0
    end

    # Prints +message+, about the command that the words +path+ name, its
    # usage, and where to read more, and returns 2: the exit status GNU and
    # BSD tools give a usage error.
    private def usage_error(message, path)
      command = ["fledge", *path].join(" ")
      @err.puts "#{command}: #{message}", @command_line.usage(path), "Try '#{command} --help'."
      2
    end

    # Prints +page+ to the error stream and returns 2, for a command line
    # that asks for nothing.
    private def refuse(page)
      @err.puts page
      2
    end
  end
end
