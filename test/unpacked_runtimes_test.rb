# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/unpacked_runtimes"

# UnpackedRuntimes (test/support/unpacked_runtimes.rb): a runtime is
# unpacked once, and what a test changes in it is found.
class UnpackedRuntimesTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    @archive = FakeRuntime.write(@dir, Fledge::MobilePlatform.find("ios"))
    @trees = UnpackedRuntimes.new
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # The runtime's rbconfig.rb, wherever the fake runtime has it.
  private def rbconfig(tree) = Dir.glob(File.join(tree.root, "**", "rbconfig.rb")).first.to_s

  def test_an_archive_is_unpacked_once
    first = @trees.tree(@archive)

    assert_same first, @trees.tree(@archive)
    assert_path_exists File.join(first.root, "lib", "ruby")
    assert_empty first.changes
  end

  def test_a_file_a_test_adds_is_found
    tree = @trees.tree(@archive)
    File.write(File.join(tree.root, "lib", "added"), "")

    assert_equal %w[lib lib/added], tree.changes
  end

  def test_a_file_a_test_rewrites_is_found
    tree = @trees.tree(@archive)
    path = rbconfig(tree)
    File.write(path, "#{File.read(path)}# changed\n")

    assert_equal [path.delete_prefix("#{tree.root}/")], tree.changes
  end

  def test_a_file_a_test_removes_is_found
    tree = @trees.tree(@archive)
    path = rbconfig(tree)
    File.delete(path)

    assert_includes tree.changes, path.delete_prefix("#{tree.root}/")
  end
end
