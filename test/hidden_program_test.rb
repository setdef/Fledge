# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/hidden_program"
require_relative "support/stand_in_program"
require "open3"

# HiddenProgram, given one folder that holds the program it hides and
# another, as Alpine's /usr/bin does. Nothing else starts programs of their
# names, as the Ruby of a stand-in would start git.
class HiddenProgramTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    @path = ENV.fetch("PATH")
    computer = Fledge::Platform.local
    %w[fledge-hidden fledge-beside].each { |name| StandInProgram.write(File.join(@dir, computer.executable(name)), "puts #{name.dump}") }
    ENV["PATH"] = [@dir, @path].join(File::PATH_SEPARATOR)
  end

  def teardown
    ENV["PATH"] = @path
    FileUtils.rm_rf(@dir)
  end

  def test_one_program_is_hidden_and_the_one_beside_it_is_not
    HiddenProgram.hide("fledge-hidden") do
      assert_raises(SystemCallError) { Open3.capture2e("fledge-hidden") }
      assert_equal "fledge-beside", Open3.capture2e("fledge-beside").first.chomp
    end

    assert_equal "fledge-hidden", Open3.capture2e("fledge-hidden").first.chomp
  end

  def test_a_program_that_is_not_there_needs_no_hiding
    before = ENV.fetch("PATH")

    HiddenProgram.hide("no-such-program") { assert_equal before, ENV.fetch("PATH") }
  end
end
