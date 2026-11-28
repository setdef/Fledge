# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require_relative "../test_helper"

# Fledge::Command runs the system's tools, which write in their
# console's encoding, such as a Windows OEM code page, not UTF-8. The
# tool here is a Ruby that loads neither RubyGems nor the RUBYOPT
# Bundler sets, which would have it load the bundle first, so it starts
# in milliseconds.
class CommandTest < Minitest::Test
  TOOL = [RbConfig.ruby, "--disable=gems,rubyopt", "-e"].freeze

  def fails(stream) = "#{stream}.write(\"tar: \\xFC\".b); #{stream}.flush; exit 1"

  def test_a_failure_written_in_another_encoding_is_quoted_not_raised
    [
      -> { Fledge::Command.run(*TOOL, fails("$stdout"), install: "x") },
      -> { Fledge::Command.read(*TOOL, fails("$stderr"), install: "x") },
    ].each do |command|
      error = assert_raises(Fledge::Error) { command.call }
      assert_match(/failed \(.*\):\ntar: \uFFFD\z/, error.message)
      assert_predicate error.message, :valid_encoding?
    end
  end

  def test_a_tool_that_cannot_run_says_why_and_how_to_get_it
    error = Fledge::Command.missing(["/usr/bin/xcodegen", "generate"], Errno::ENOENT.new, install: "Install XcodeGen.")

    assert_instance_of Fledge::Error, error
    assert_equal "fledge build needs xcodegen, which it could not run (No such file or directory). Install XcodeGen.", error.message
  end

  def test_a_tool_that_cannot_run_and_has_no_way_to_get_it_ends_at_the_reason
    error = Fledge::Command.missing(["nm"], Errno::EACCES.new)

    assert_equal "fledge build needs nm, which it could not run (Permission denied).", error.message
  end
end
