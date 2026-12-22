# frozen_string_literal: true

require_relative "../error"
require_relative "command_line/mistake"
require_relative "command_line/refusal"

module Fledge
  class CLI
    # Reads +fledge+'s command line, and writes its help and usage, from
    # its usage spec (docs/reference/fledge.usage.kdl), with
    # ferro-usage_lib, which binds the library behind the usage CLI. The
    # spec is then the one description of the command line.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::CLI::CommandLine.new.read(%w[build --out dist2 bin/greet])
    #   # => #<data command=["build"], values={"path" => "bin/greet", "out" => "dist2"}>
    #--
    # SPDX-SnippetEnd
    #++
    class CommandLine
      # The usage spec, which the gem packages.
      SPEC = File.expand_path("../../../docs/reference/fledge.usage.kdl", __dir__.to_s)

      # The flags that ask for help, wherever they come before <tt>--</tt>.
      HELP_FLAGS = %w[-h --help].freeze

      # A line that asks to run +command+, the words that name it, with
      # +values+, what each flag and argument takes, by the spec's name.
      Invocation = Data.define(:command, :values)

      # A line that asks to run +command+, the words that name it, which
      # hands every word after them, +words+, to another program.
      Handoff = Data.define(:command, :words)

      # A line that asks for +page+, a help page.
      Help = Data.define(:page)

      # A line that asks for the version.
      Version = Data.define

      # The Invocation that the words +argv+ after +command+ make, for a
      # command that is handed its own arguments. Raises
      # Fledge::UsageError for a mistake, and for a request for help or
      # the version, which only the whole command line takes.
      def self.values_of(command, argv)
        read = new.read([*command, *argv])
        return read.values if read.is_a?(Invocation)

        raise UsageError.new("takes no help or version here", command: ["fledge", *command].join(" "))
      end

      # The usage spec, read once. The gem that reads it loads here, not
      # with fledge, since CI's steps and tasks load fledge on a Ruby
      # without its bundle, and read no command line.
      def self.spec
        @spec ||= begin
          require "ferro/usage_lib"
          Ferro::UsageLib::Spec.parse_file(SPEC).freeze
        end
      end

      # Creates a reader of +spec+.
      def initialize(spec = CommandLine.spec)
        @spec = spec
      end

      # What the words +argv+ after +fledge+ ask for: an Invocation, a
      # Handoff, a Help, or a Version. Raises Mistake, naming the command reached,
      # for a line that the spec does not take.
      #
      # A help flag wins wherever it comes before <tt>--</tt>, whatever
      # else the line holds, since a person adds it to the end of a line
      # that went wrong (clig.dev, "Help"): usage-lib stops at the first
      # mistake before it.
      def read(argv)
        return Handoff.new(command: argv.take(1), words: argv.drop(1)) if hands_on?(argv.first)

        words = [@spec.bin, *argv]
        flags = argv.take_while { |word| word != "--" } & HELP_FLAGS
        return Help.new(help(reached(words), long: flags.include?("--help"))) unless flags.empty?

        bind(words)
      rescue Ferro::UsageLib::Miette::Error => e
        raise mistake(words.to_a, e.message)
      end

      # The help page of the command that the words +path+ name, the short
      # one of <tt>-h</tt> or the long one of <tt>--help</tt>.
      def help(path = [], long: false)
        Ferro::UsageLib::Docs::Cli.render_help(@spec, command(path), long)
      end

      # The usage of each command that runs something at or below the one
      # +path+ names, as a usage error prints it.
      def usage(path)
        leaves(command(path)).each_with_index.map do |leaf, index|
          "#{index.zero? ? 'Usage:' : '      '} fledge #{leaf.usage}\n"
        end.join
      end

      # Whether the command +name+ takes no help flag, so that every word
      # after it, help flags and all, is another program's.
      private def hands_on?(name)
        !!@spec.cmd.subcommands[name.to_s]&.disable_help_flag
      end

      private def bind(words)
        output = parser.explain(words)
        error, = output.errors
        case error
        when nil then invocation(output, words)
        when Ferro::UsageLib::Error::UsageErr::Help then Help.new(help(reached(words), long: true))
        when Ferro::UsageLib::Error::UsageErr::Version then Version.new
        else raise mistake(words, error.message)
        end
      end

      # The command that +output+ names, with what each flag and argument
      # takes. usage takes an empty value after <tt>=</tt>, and fledge
      # takes none.
      private def invocation(output, words)
        flags = output.flags.to_h { |flag, value| [flag.name, value.to_s] }
        empty = flags.key("")
        raise without_value(words, empty) if empty

        values = output.args.to_h { |arg, value| [arg.name, value.to_s] }.merge(flags)
        Invocation.new(command: output.cmds.drop(1).map(&:name), values:)
      end

      # The mistake in +words+, in fledge's words, or else in usage-lib's,
      # +otherwise+.
      private def mistake(words, otherwise)
        refusal, path = refusal(words)
        Mistake.new(refusal.message || otherwise, path)
      end

      private def without_value(words, name)
        refusal, path = refusal(words)
        Mistake.new(refusal.needs("--#{name}", name), path)
      end

      # The Refusal of +words+, and the words that name the command they
      # reach.
      private def refusal(words)
        tokens = tokens(words)
        path = path_of(tokens)
        [Refusal.new(path:, command: command(path), words:, tokens:), path]
      end

      # A parser for one line: usage-lib uses one up.
      private def parser
        Ferro::UsageLib::Parser.new(@spec).with_env({})
      end

      # What usage-lib made of each word, up to the first it refused.
      private def tokens(words)
        parser.explain_refused(words).tokens
      rescue Ferro::UsageLib::Parse::Refused => e
        e.tokens
      end

      # The words that name the command +words+ reach.
      private def reached(words)
        path_of(tokens(words))
      end

      private def path_of(tokens)
        tokens.flat_map(&:roles).filter_map do |role|
          role.name if role.is_a?(Ferro::UsageLib::Parse::TokenRole::Command)
        end
      end

      private def command(path)
        path.reduce(@spec.cmd) { |command, name| command.subcommands.fetch(name) }
      end

      private def leaves(command)
        below = command.subcommands.values
        below.empty? ? [command] : below.flat_map { |subcommand| leaves(subcommand) }
      end
    end
  end
end
