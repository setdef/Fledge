# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "json"
require "open3"
require "shellwords"
require "stringio"
require "fledge/cli"

# What test/integration/command_line_contract_test.rb compares: the
# command lines the Usage spec defines, and for each one what `usage
# explain` makes of it and what Fledge's own parsers make of it, both
# read as an Outcome.
module CommandLineContract
  # The spec the contract is about.
  SPEC_PATH = File.expand_path("../../docs/reference/fledge.usage.kdl", __dir__)

  # How a command line ends. +kind+ is :accepted, :refused, or :info (the
  # help or the version). For an accepted line, +command+ is the words
  # of the command it runs and +values+ what each flag and the PATH
  # bind to, the spec's defaults included.
  Outcome = Data.define(:kind, :command, :values) do
    def self.of(kind, command: nil, values: nil) = new(kind:, command:, values:)

    def to_s = (kind == :accepted) ? "accepted #{command.join(' ')} #{values}" : kind.to_s
  end

  # One command of the spec, from `usage generate json`.
  Command = Data.define(:path, :flags, :args, :commands, :examples) do
    # This command and every one below it.
    def all = [self, *commands.flat_map(&:all)]

    # The flags' defaults, and the PATH's, by name.
    def defaults
      given = flags.filter_map { |flag| [flag.name, flag.default] if flag.default }
      given += args.filter_map { |arg| [arg.name, arg.default] if arg.default }
      given.to_h
    end
  end

  # One flag of a command: +switches+ are its spellings, such as -o and
  # --out.
  Flag = Data.define(:name, :switches, :requires, :conflicts, :default) do
    def long = switches.grep(/\A--/)
    def short = switches - long
  end

  # One argument of a command.
  Arg = Data.define(:name, :default)

  # The spec, read by usage itself, as `usage generate json` writes it.
  class Spec
    def self.load
      json, status = Open3.capture2("usage", "generate", "json", "--file", SPEC_PATH)
      raise "usage generate json failed on #{SPEC_PATH}" unless status.success?

      new(JSON.parse(json))
    rescue Errno::ENOENT
      raise "usage is not installed: mise install puts it on PATH, and this test cannot run without it"
    end

    def initialize(json)
      @json = json
    end

    # The program's own command, which holds the others.
    def root = command(@json.fetch("cmd"), [])

    # Every command line the spec's examples show, as the words after fledge.
    def examples
      codes = @json.fetch("examples").map { |example| example.fetch("code") } + root.all.flat_map(&:examples)
      codes.map { |code| Shellwords.split(code).drop(1) }.uniq
    end

    private def command(json, path)
      subcommands = json.fetch("subcommands").map { |name, sub| command(sub, [*path, name]) }
      Command.new(path:, flags: json.fetch("flags").map { |flag| flag(flag) }, args: json.fetch("args").map { |arg| arg(arg) },
        commands: subcommands, examples: json.fetch("examples").map { |example| example.fetch("code") })
    end

    private def flag(json)
      switches = json.fetch("short").map { |letter| "-#{letter}" } + json.fetch("long").map { |word| "--#{word}" }
      Flag.new(name: json.fetch("name"), switches:, requires: json.fetch("requires", []), conflicts: json.fetch("conflicts", []),
        default: json["default"]&.first)
    end

    private def arg(json) = Arg.new(name: json.fetch("name"), default: json["default"]&.first)
  end

  # The command lines to compare, made from the spec: each command bare,
  # with a word too many, and with each of its flags in each spelling,
  # with and without a value, repeated, attached, and out of place; the
  # flags of its siblings and the ones Fledge has removed, which it
  # refuses; the front of each flag's and command's name, which Usage
  # refuses; and the spec's examples.
  class Cases
    # Flags that earlier versions of Fledge took, and the spec does not.
    REMOVED = [%w[-t x86_64-linux], %w[--target x86_64-linux], %w[--target=x86_64-linux]].freeze

    def initialize(spec)
      @spec = spec
    end

    # Every command line, as the words after fledge.
    def all
      (commands.flat_map { |command| for_command(command) } + @spec.examples + [%w[--version], %w[-V], %w[-h], %w[--help]]).uniq
    end

    # The commands that run something: the ones with no commands below.
    def commands = @spec.root.all.select { |command| command.commands.empty? && !command.path.empty? }

    private def for_command(command)
      path = command.path
      [
        path,
        [*path, "x"],
        [*path, "x", "y"],
        [*path, "-h"],
        [*path, "--help"],
        [*path, "--"],
        [*path, "--", "x"],
        [*path, "--", "--nope"],
        [*path, "--", "-h"],
        [*path, "-"],
        [*path, "--nope"],
        [*path, "-n"],
        [*path, "x", "--nope"],
        *REMOVED.map { |words| [*path, *words] },
        *parents(path),
        *fronts(command),
        *siblings(command),
] + command.flags.flat_map { |flag| flag_cases(command, flag) }
    end

    # The commands above this one, which need a subcommand.
    private def parents(path) = (1...(path.size)).map { |size| [*path.first(size)] + ["nope"] } + (1...(path.size)).map { |size| path.first(size) }

    # The front of the command's name, and of each of its flags', which no word of the spec is.
    private def fronts(command)
      *parents, name = command.path
      [[*parents, name[0...-1].to_s], [*parents, name[0].to_s]] +
        command.flags.flat_map { |flag| flag.long.flat_map { |switch| [[*command.path, switch[0...-1].to_s], [*command.path, switch[0, 3].to_s]] } }
    end

    # Each flag of another command, which this one does not take.
    private def siblings(command)
      others = @spec.root.all.reject { |other| other.path == command.path }.flat_map(&:flags)
      others.reject { |flag| command.flags.any? { |own| own.switches.intersect?(flag.switches) } }
        .flat_map { |flag| [[*command.path, flag.switches.last, "v"], [*command.path, "#{flag.switches.last}=v"]] }
    end

    private def flag_cases(command, flag)
      path = command.path
      flag.switches.flat_map do |switch|
        [
          [*path, switch, "v"],
          [*path, switch],
          [*path, switch, "v", "p"],
          [*path, "p", switch, "v"],
          [*path, switch, "v", switch, "w"],
          [*path, switch, "-x"],
          [*path, switch, "--"],
          [*path, switch, "--", "p"],
          [*path, "#{switch}=v"],
          [*path, "#{switch}="],
          [*path, "#{switch}=-x"],
          [switch, "v", *path],
          [*path.first(1), switch, "v", *path.drop(1)],
          *attached(path, switch),
]
      end + requires(path, flag)
    end

    # A short flag with its value in its word: -ov, -o=v.
    private def attached(path, switch) = switch.match?(/\A-[^-]\z/) ? [[*path, "#{switch}v"], [*path, "#{switch}==v"], [*path, "#{switch}vv=w"]] : []

    private def requires(path, flag)
      switch = flag.switches.last
      (flag.requires + flag.conflicts).flat_map { |other| [[*path, switch, "v", other, "w"], [*path, other, "w", switch, "v"]] }
    end
  end

  # A kind of command line on which usage and Fledge differ and are
  # meant to: +reason+ says why, and +covers+ answers for the words of a
  # line, usage's Outcome, and Fledge's whether the difference is this
  # kind's.
  Known = Data.define(:reason, :covers)

  # What the contract lets differ.
  class Exceptions
    # The switches of every flag of the spec, which all take a value.
    def initialize(spec)
      switches = spec.root.all.flat_map(&:flags).flat_map(&:switches).uniq
      @list = [
        Known.new(
          "a flag followed by a word that starts with a dash: usage reads a missing value, and Fledge, as getopt does, takes the word as the value",
          lambda { |argv, usage, fledge|
            usage.kind == :refused && fledge.kind == :accepted && argv.each_cons(2).any? { |before, word| switches.include?(before) && word.match?(/\A-./) }
          },
        ),
        Known.new(
          "a long flag with an empty value after its =: usage binds the empty string, and Fledge refuses it, since no flag takes an empty value",
          -> (argv, usage, fledge) { usage.kind == :accepted && fledge.kind == :refused && argv.any? { |word| word.match?(/\A--[a-z-]+=\z/) } },
        ),
      ]
    end

    attr_reader :list

    # The known kind the difference on +argv+ belongs to, or nil.
    def for(argv, usage, fledge) = @list.find { |known| known.covers.call(argv, usage, fledge) }
  end

  # Asks `usage explain` how a command line binds to the spec.
  class Usage
    # Roles that say usage refused a word.
    REFUSED = %w[unknown_flag unread refused].freeze

    def initialize(spec)
      @defaults = spec.root.all.to_h { |command| [command.path, command.defaults] }
    end

    # The Outcomes of +lines+, in order. Each line is explained in a
    # process of its own, so the lines go several at a time.
    def outcomes(lines)
      queue = Queue.new
      lines.each_with_index { |line, index| queue << [line, index] }
      queue.close
      found = Array.new(lines.size)
      Array.new(8) do
        Thread.new do
          while (job = queue.pop)
            found[job.last] = outcome(job.first)
          end
        end
      end.each(&:join)
      found
    end

    # The Outcome of +argv+, the words after fledge.
    def outcome(argv)
      out, status = Open3.capture2("usage", "explain", "--format", "json", "--file", SPEC_PATH, "--", "fledge", *argv)
      raise "usage explain failed on #{argv.inspect}" unless status.success?

      read(JSON.parse(out))
    end

    private def read(report)
      roles = report.fetch("tokens").flat_map { |token| token.fetch("roles") }
      return Outcome.of(:refused) if report["refused"] || !report.fetch("errors").empty? || roles.any? { |role| REFUSED.include?(role.fetch("kind")) }
      return Outcome.of(:info) if roles.any? { |role| role.fetch("kind") == "builtin" }

      command = report.fetch("command").drop(1)
      Outcome.of(:accepted, command:, values: @defaults.fetch(command, {}).merge(bound(roles)))
    end

    # What each flag and the PATH were given, the last one winning.
    private def bound(roles)
      roles.each_with_object({}) do |role, found|
        case role.fetch("kind")
        when "value", "arg" then found[role.fetch("name")] = role.fetch("values").last
        end
      end
    end
  end

  # Asks Fledge's own parsers, through Fledge::CLI, what a command line
  # means: the CLI dispatches as it does when it runs, and the parsers
  # read the words, and the build the command would start never does.
  class Parsed
    # Stops a command once its options are read.
    class Stop < StandardError; end

    # Hands what a parser read to the probe in the current thread, if
    # there is one, and stops the command.
    module Probe
      def parse(argv, **)
        options = super
        probe = Thread.current[:command_line_contract_probe] or return options
        probe.call(self, options, **)
        raise Stop
      end
    end

    [Fledge::CLI::Build::Options, Fledge::CLI::Phone::Run::Options].each { |parser| parser.singleton_class.prepend(Probe) }

    # The Outcome of +argv+, the words after fledge.
    def outcome(argv)
      read = nil
      Thread.current[:command_line_contract_probe] = -> (parser, options, **kwargs) { read = [parser, options, kwargs] }
      out = StringIO.new
      status = Fledge::CLI.new(help_path: File.expand_path("../../exe/fledge", __dir__), out:, err: StringIO.new).call(argv)
      return read ? accepted(argv, *read) : Outcome.of(:info) if status.zero?

      Outcome.of(:refused)
    rescue Stop
      accepted(argv, *read)
    ensure
      Thread.current[:command_line_contract_probe] = nil
    end

    private def accepted(argv, parser, options, kwargs)
      command = if parser == Fledge::CLI::Phone::Run::Options then [argv.first, "run"]
      elsif kwargs[:phone] then [kwargs[:phone], "project"]
      else ["build"]
      end
      values = options.to_h.compact.transform_keys { |name| name.to_s.tr("_", "-") }
      Outcome.of(:accepted, command:, values:)
    end
  end
end
