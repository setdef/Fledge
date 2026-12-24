# frozen_string_literal: true

require_relative "test_helper"
require "rbconfig"

# Fledge::Command, which runs the tools a build hands its work to. Ruby
# stands in for a tool, since every computer that runs the tests has it.
class CommandFolderAndMissingToolTest < Minitest::Test
  def test_runs_a_tool_in_the_folder_it_is_given
    Dir.mktmpdir do |folder|
      output = Fledge::Command.run(RbConfig.ruby, "-e", "print Dir.pwd", install: "Install Ruby.", chdir: folder)

      assert_equal File.realpath(folder), File.realpath(output)
    end
  end

  def test_a_tool_this_computer_lacks_says_how_to_get_it
    [:run, :read].each do |way|
      error = assert_raises(Fledge::Error) { Fledge::Command.public_send(way, "fledge-no-such-tool", install: "Install it.") }

      assert_match(/\Afledge could not run fledge-no-such-tool \(.+\)\. Install it\.\z/, error.message)
    end
  end
end
