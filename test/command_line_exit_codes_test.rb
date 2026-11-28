# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "test_helper"
require "kdl"
require "stringio"
require "fledge/cli"

# The exit statuses that docs/reference/fledge.usage.kdl lists in its
# exit_code nodes are the ones the command returns. usage explain cannot
# show a status, so test/integration/command_line_contract_test.rb leaves
# them to this test, which reads the spec with the kdl gem and runs the
# CLI in this process.
class CommandLineExitCodesTest < Minitest::Test
  SPEC = KDL.parse(File.read(File.expand_path("../docs/reference/fledge.usage.kdl", __dir__)))
  EXE = File.expand_path("../exe/fledge", __dir__)

  # One command line for each status fledge itself returns.
  SCENARIOS = { 0 => ["--version"], 1 => ["build", "no-such-program.rb"], 2 => ["frobnicate"] }.freeze

  def test_the_spec_lists_the_statuses_the_command_returns
    assert_equal SCENARIOS.keys, codes(SPEC.nodes)
  end

  def test_each_status_is_what_the_command_line_that_has_it_returns
    SCENARIOS.each do |status, argv|
      assert_equal status, Fledge::CLI.new(help_path: EXE, out: StringIO.new, err: StringIO.new).call(argv), argv.inspect
    end
  end

  # A command lists only statuses the program lists, and a phone's run
  # lists the two it can end with: the program's own status, or that
  # fledge could not build or run it.
  def test_each_command_lists_statuses_the_program_lists
    commands.each do |path, node|
      assert_empty codes(node.children) - codes(SPEC.nodes), path.join(" ")
    end
    runs = commands.select { |path, _| path.last == "run" }

    assert_equal [%w[android run], %w[ios run]], runs.keys.sort
    runs.each { |path, node| assert_equal [0, 1], codes(node.children), path.join(" ") }
  end

  def test_a_phones_run_returns_the_programs_status_or_one
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "fledge.kdl"), "name Basket\nidentifier \"com.example.Basket\"\n")
      program = File.join(dir, "phone.rb")
      File.write(program, "puts 1\n")
      {
        [0, 0] => 0,
        [0, 1] => 1,
        [1, 0] => 1,
      }.each do |(built, ran), status|
        run = Fledge::CLI::Phone::Run.new(
          out: StringIO.new, err: StringIO.new, phone: Fledge::MobilePlatform.new(name: "ios"),
          build: lambda { |_arguments, printed|
            printed.puts File.join(dir, "Basket-ios")
            built
          },
          run: -> (*) { ran },
        )

        assert_equal status, run.call([program]), "build #{built}, program #{ran}"
      end
    end
  end

  private def codes(nodes) = nodes.select { |node| node.name == "exit_code" }.map { |node| node.arguments.first.value }.sort

  # Each command of the spec, by the words that name it.
  private def commands(nodes = SPEC.nodes, path = [])
    nodes.select { |node| node.name == "cmd" }.each_with_object({}) do |node, found|
      words = [*path, node.arguments.first.value]
      found[words] = node
      found.merge!(commands(node.children, words))
    end
  end
end
