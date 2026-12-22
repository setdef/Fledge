# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "rbconfig"
require "shellwords"
require "stringio"
require "fledge/cli"

# What the usage spec and the help pages that fledge prints from it have
# to hold, for every command of the spec.
class CommandLineSpecTest < Minitest::Test
  SPEC = Fledge::CLI::CommandLine.spec

  # Each command of the spec and the words that name it.
  def self.commands(command = SPEC.cmd, path = [])
    [[path, command], *command.subcommands.flat_map { |name, sub| commands(sub, [*path, name]) }]
  end
  COMMANDS = commands.freeze
  private_constant :SPEC, :COMMANDS

  def test_every_command_that_runs_has_what_runs_it
    runs = COMMANDS.filter_map { |path, command| path if command.subcommands.empty? }

    assert_equal runs.sort, (Fledge::CLI::COMMANDS.keys + Fledge::CLI::HANDOFFS.keys).sort
    assert_predicate Fledge::CLI::COMMANDS, :frozen?
    assert_predicate Fledge::CLI::HANDOFFS, :frozen?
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

  # fledge bundle --help is Bundler's, so fledge help bundle is what
  # prints the long page of bundle.
  def test_each_short_page_says_how_to_read_more
    command_line = Fledge::CLI::CommandLine.new
    COMMANDS.each do |path, _|
      more = (path == ["bundle"]) ? "fledge help bundle" : "#{['fledge', *path].join(' ')} --help"

      assert_includes command_line.help(path), "Run #{more} for more.\n"
    end
  end

  # About two screens of a terminal.
  def test_the_long_page_of_build_fits_in_two_screens
    assert_operator Fledge::CLI::CommandLine.new.help(["build"], long: true).lines.size, :<=, 60
  end

  # Whatever a person types is read or refused, and never ends in a
  # backtrace.
  def test_no_line_of_the_specs_words_ends_in_anything_but_a_usage_error
    command_line = Fledge::CLI::CommandLine.new
    words = COMMANDS.flat_map { |path, command| path + command.flags.flat_map { |flag| flag.long.map { |name| "--#{name}" } } }
    words = (words + ["-o", "-d", "-x", "--", "-", "a", "--out=", "-h", "help", "-V"]).uniq
    lines = COMMANDS.map(&:first).flat_map { |path| words.product(words).map { |pair| path + pair } }

    lines.each do |line|
      command_line.read(line)
    rescue Fledge::UsageError => e
      refute_empty e.message, line.inspect
    end
  end

  # CI runs steps of its own, such as .github/scripts/read-system-opengl.rb,
  # on a Ruby without Fledge's bundle, so loading fledge needs no gem: only
  # reading a command line does.
  def test_fledge_and_cis_tasks_load_on_a_ruby_without_gems
    # bundle exec's variables would set the bundle up in the child too.
    unbundled = ENV.keys.grep(/\A(RUBY|BUNDLE|GEM_)/).to_h { |name| [name, nil] }
    %w[lib/fledge tasks/mobile_parity].each do |feature|
      out, status = Open3.capture2e(unbundled, RbConfig.ruby, "--disable-gems", "-e", "require ARGV.first", File.expand_path("../#{feature}", __dir__))

      assert_predicate status, :success?, out
    end
  end

  # usage-lib's own words stand for a mistake that fledge words no better.
  def test_a_refusal_fledge_has_no_words_for_says_nothing
    command = Fledge::CLI::CommandLine.spec.cmd.subcommands.fetch("build")
    refusal = Fledge::CLI::CommandLine::Refusal.new(path: ["build"], command:, words: %w[fledge build], tokens: [])

    assert_nil refusal.message
  end

  def test_a_build_run_for_a_phone_names_the_phones_project
    phone = Fledge::MobilePlatform.find("ios")
    build = Fledge::CLI::Build.new(out: StringIO.new, err: StringIO.new, phone:)

    error = assert_raises(Fledge::UsageError) { build.call(["--sign", "me"]) }

    assert_equal ["--sign signs desktop apps; sign a phone's app with Xcode or Gradle", "fledge ios project"], [error.message, error.command]
  end

  def test_every_example_of_the_spec_is_a_line_fledge_takes
    command_line = Fledge::CLI::CommandLine.new
    examples = [SPEC, *COMMANDS.map(&:last)].flat_map(&:examples).map(&:code)

    refute_empty examples
    examples.each do |example|
      assert_includes [Fledge::CLI::CommandLine::Invocation, Fledge::CLI::CommandLine::Handoff], command_line.read(Shellwords.split(example).drop(1)).class, example
    end
  end
end
