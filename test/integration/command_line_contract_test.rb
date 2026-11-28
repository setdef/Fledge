# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "../test_helper"
require_relative "../support/command_line_contract"

# Checks that Fledge's parsers and `usage explain` agree on every command
# line that docs/reference/fledge.usage.kdl defines, in the way that
# matters to a person: whether the line is accepted, which command it
# runs, and what each flag and the PATH bind to, defaults included.
# Where the wording of a refusal differs, they still agree.
#
# It runs where usage is installed, and fails where it is not, since a
# skipped check drops a system's coverage. It starts one usage process
# for each line, so it is an integration test.
#
# usage cannot show four things, which the unit tests check: the exit
# status each command ends with (test/command_line_exit_codes_test.rb),
# the message of each refusal (test/cli_test.rb and
# test/build_command_test.rb), the help text, which Fledge prints from
# exe/fledge, and the build or run a command line starts.
class CommandLineContractTest < Minitest::Test
  SPEC = CommandLineContract::Spec.load
  CASES = CommandLineContract::Cases.new(SPEC).all
  USAGE = CommandLineContract::Usage.new(SPEC).outcomes(CASES)
  EXCEPTIONS = CommandLineContract::Exceptions.new(SPEC)
  DIFFERENCES = begin
    parsed = CommandLineContract::Parsed.new
    CASES.zip(USAGE).filter_map do |argv, usage|
      fledge = parsed.outcome(argv)
      [argv, usage, fledge, EXCEPTIONS.for(argv, usage, fledge)] unless usage == fledge
    end
  end
  private_constant :SPEC, :CASES, :USAGE, :EXCEPTIONS, :DIFFERENCES

  # A change to the spec adds lines to compare, with no change here.
  def test_fledge_and_usage_agree_on_every_command_line_the_spec_defines
    unknown = DIFFERENCES.reject { |_, _, _, known| known }

    assert_empty unknown.map { |argv, usage, fledge| "fledge #{argv.join(' ')}: usage #{usage}, fledge #{fledge}" }
  end

  # An exception that no line needs any more is out of date, so it goes.
  def test_every_known_difference_is_still_one
    used = DIFFERENCES.filter_map { |_, _, _, known| known }.uniq

    assert_empty EXCEPTIONS.list - used
  end

  # --target and -t are refused by usage, which does not list them, and by Fledge, which says they are gone.
  def test_the_flags_fledge_took_away_are_refused_by_both
    removed = CASES.zip(USAGE).select { |argv, _| argv.any? { |word| word.match?(/\A(?:-t|--target)(?:=|\z)/) } }

    refute_empty removed
    assert(removed.all? { |_, usage| usage.kind == :refused })
  end

  # Every command, and every switch of every flag, is in some line.
  def test_the_lines_use_every_command_and_every_switch
    words = CASES.flatten

    assert_empty SPEC.root.all.reject { |command| command.path.empty? || CASES.any? { |argv| argv.first(command.path.size) == command.path } }.map(&:path)
    assert_empty SPEC.root.all.flat_map(&:flags).flat_map(&:switches).uniq - words
  end
end
