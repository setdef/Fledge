# frozen_string_literal: true

require_relative "test_helper"
require "stringio"
require "tmpdir"

# What a phone's extension build says when one of its commands fails
# (Fledge::MobileExtensions::Runner).
class MobileRunnerTest < Minitest::Test
  # The message of a command that fails on the computer +host+, with
  # +path+ for its PATH.
  private def failure(host, path)
    runner = Fledge::MobileExtensions::Runner.new(log: StringIO.new, env: {}, host: Fledge::Platform.find(host))

    assert_raises(Fledge::Error) { runner.call({ "PATH" => path }, RbConfig.ruby, "-e", "exit 1", what: "compiling tally") }.message
  end

  # A computer may have the NDK's make and no shell, which a gem's build
  # can need.
  def test_a_windows_computer_with_no_shell_is_told_what_needs_one_and_what_to_install
    Dir.mktmpdir do |folder|
      message = failure("x64-mingw-ucrt", folder)

      assert message.start_with?("compiling tally failed; the tools' output is above\n"), message
      assert_includes message, "no sh on its PATH"
      assert_includes message, "a space in its name"
      assert_includes message, "Git for Windows"
    end
  end

  def test_a_computer_with_a_shell_or_no_need_to_look_for_one_is_told_only_what_failed
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, "sh.exe"), "")

      assert_equal "compiling tally failed; the tools' output is above", failure("x64-mingw-ucrt", [File.join(folder, "none"), folder].join(File::PATH_SEPARATOR))
      assert_equal "compiling tally failed; the tools' output is above", failure("x86_64-linux", folder)
    end
  end
end
