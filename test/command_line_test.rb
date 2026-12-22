# frozen_string_literal: true

require_relative "test_helper"
require "shellwords"
require "fledge/cli"

# What the usage spec and the help pages that fledge prints from it have
# to hold, for every command of the spec.
class CommandLineSpecTest < Minitest::Test
  SPEC = Ferro::UsageLib::Spec.from_str(File.read(Fledge::CLI::CommandLine::SPEC, encoding: Encoding::UTF_8)).freeze

  # Each command of the spec and the words that name it.
  def self.commands(command = SPEC.cmd, path = [])
    [[path, command], *command.subcommands.flat_map { |name, sub| commands(sub, [*path, name]) }]
  end
  COMMANDS = commands.freeze
  private_constant :SPEC, :COMMANDS

  def test_every_command_that_runs_has_what_runs_it
    runs = COMMANDS.filter_map { |path, command| path if command.subcommands.empty? }

    assert_equal runs.sort, Fledge::CLI::COMMANDS.keys.sort
    assert_predicate Fledge::CLI::COMMANDS, :frozen?
  end

  # A terminal is 80 columns wide, and usage-lib wraps only what it
  # can: not an example, nor a line of the spec that ends early.
  def test_every_page_reads_in_80_columns
    command_line = Fledge::CLI::CommandLine.new
    wide = COMMANDS.flat_map do |path, _|
      [false, true].flat_map { |long| command_line.help(path, long:).lines.map(&:chomp).select { |line| line.length > 80 } }
    end

    assert_empty wide
  end

  def test_each_short_page_says_that_help_has_more
    command_line = Fledge::CLI::CommandLine.new
    COMMANDS.each do |path, _|
      name = ["fledge", *path].join(" ")

      assert_includes command_line.help(path), "Run #{name} --help for more.\n"
    end
  end

  # About two screens of a terminal.
  def test_the_long_page_of_build_fits_in_two_screens
    assert_operator Fledge::CLI::CommandLine.new.help(["build"], long: true).lines.size, :<=, 60
  end

  def test_every_example_of_the_spec_is_a_line_fledge_takes
    command_line = Fledge::CLI::CommandLine.new
    examples = [SPEC, *COMMANDS.map(&:last)].flat_map(&:examples).map(&:code)

    refute_empty examples
    examples.each do |example|
      assert_kind_of Fledge::CLI::CommandLine::Invocation, command_line.read(Shellwords.split(example).drop(1)), example
    end
  end
end
