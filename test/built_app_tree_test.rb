# frozen_string_literal: true

require_relative "test_helper"

# What an app built from another takes from the old one in place of a
# runtime's archive: its modes and links are the disk's, since it is built
# on its own system.
class BuiltAppTreeTest < Minitest::Test
  # A stand-in for the old app, whose runtime is one file in one folder.
  Old = Struct.new(:files) do
    def copy_into(folder, _app_names)
      files.each do |path|
        FileUtils.mkdir_p(File.dirname(File.join(folder, path)))
        File.binwrite(File.join(folder, path), path)
      end
    end
  end

  def setup
    @dir = Dir.mktmpdir
    @tools = File.join(@dir, "tools")
    FileUtils.mkdir_p(@tools)
    File.binwrite(File.join(@tools, "stamp"), "")
    @launcher = File.join(@dir, "launcher")
    File.binwrite(@launcher, "")
    File.chmod(0o700, @launcher)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def tree(tools: @tools)
    Fledge::BuiltApp::Tree.new(Old.new(["lib/a.rb"]), launchers: -> (_name) { @launcher }, tools:, app_names: [])
  end

  # The mode the disk here gives +path+: a Windows disk keeps no
  # executable bit.
  def mode(path) = File.stat(path).mode & 0o7777

  def test_moving_it_in_returns_the_entries_of_what_it_copied
    into = File.join(@dir, "app")

    entries = tree.move_into(into)

    assert_equal [["lib", :directory, mode(File.join(into, "lib"))], ["lib/a.rb", :file, mode(File.join(into, "lib", "a.rb"))]],
      entries.map { |entry| [entry.path, entry.type, entry.mode] }
  end

  def test_its_launchers_and_tools_have_the_modes_the_disk_gives_them
    assert_equal ["launcher", mode(@launcher)], tree.launcher_entry("launcher").then { |entry| [entry.path, entry.mode] }
    assert_equal [["tools/stamp", mode(File.join(@tools, "stamp"))]], tree.tool_entries.map { |entry| [entry.path, entry.mode] }
    assert_empty tree(tools: nil).tool_entries
  end
end
