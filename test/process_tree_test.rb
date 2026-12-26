# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/process_tree"

# What ProcessTree asks of Windows to end the trees it started
# (tasks/process_tree.rb), with a stand-in for taskkill. The processes
# themselves are ended in test/integration/process_tree_test.rb.
class ProcessTreeCommandTest < Minitest::Test
  # One taskkill after another takes as many times as long, which on a
  # busy computer is longer than the check has left.
  def test_on_windows_one_taskkill_ends_every_tree
    asked = []
    ProcessTree.define_singleton_method(:system) { |*command| asked << command.grep(String) }
    begin
      ProcessTree.end_trees([101, 102], windows: true, signal: "TERM")
      ProcessTree.end_trees([], windows: true, signal: "KILL")
    ensure
      ProcessTree.singleton_class.remove_method(:system)
    end

    assert_equal [%w[taskkill /T /F /PID 101 /PID 102]], asked
  end
end
