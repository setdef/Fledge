# frozen_string_literal: true

require_relative "test_helper"

# What a build tells of a macOS file that would not find a library its gem
# carries (Fledge::Linkage::Refusals), on every system.
# test/integration/linkage_mach_o_test.rb judges files that Xcode links.
class LinkageRefusalsTest < Minitest::Test
  def refusals
    Fledge::Linkage::Refusals.new("darwin")
  end

  def carried(library, *copies, searched: [], folder: "", removed: [])
    Fledge::Linkage::Carried.new(library, copies, searched, folder, removed)
  end

  def test_a_library_that_is_not_where_the_file_names_it_is_told_with_where_it_is
    assert_equal "linked 1.0.0's lib/ext.bundle needs @loader_path/libfoo.dylib, which is not there: the gem carries libfoo.dylib at " \
      "vendor/libfoo.dylib, so the app could not load it on another computer. Build the gem so that the file names the library where " \
      "it is, such as @loader_path/../vendor/libfoo.dylib.",
      refusals.unplaced("linked 1.0.0", "lib/ext.bundle", [carried("@loader_path/libfoo.dylib", "vendor/libfoo.dylib")])
  end

  def test_several_libraries_that_are_not_where_the_file_names_them_are_one_refusal
    assert_equal "linked 1.0.0's lib/ext.bundle needs @loader_path/a.dylib, @loader_path/b.dylib, and @loader_path/c.dylib, which are not " \
      "there: the gem carries a.dylib at vendor/a.dylib, b.dylib at vendor/b.dylib, ports/b.dylib, and c.dylib at vendor/c.dylib, so the " \
      "app could not load them on another computer. Build the gem so that the file names the libraries where they are, such as " \
      "@loader_path/../vendor/a.dylib, @loader_path/../vendor/b.dylib, and @loader_path/../vendor/c.dylib.",
      refusals.unplaced("linked 1.0.0", "lib/ext.bundle", [
        carried("@loader_path/a.dylib", "vendor/a.dylib"),
        carried("@loader_path/b.dylib", "vendor/b.dylib", "ports/b.dylib"),
        carried("@loader_path/c.dylib", "vendor/c.dylib"),
      ])
  end

  def test_several_libraries_that_no_run_path_reaches_are_one_refusal
    found = [
      carried("@rpath/a.dylib", "vendor/a.dylib", searched: %w[/opt/a /opt/b], folder: "vendor", removed: %w[/opt/c]),
      carried("@rpath/b.dylib", "lib/b.dylib", searched: %w[/opt/a /opt/b], folder: "lib", removed: %w[/opt/c]),
    ]

    assert_equal "linked 1.0.0's lib/ext.bundle needs @rpath/a.dylib and @rpath/b.dylib, which the gem carries at vendor/a.dylib, " \
      "lib/b.dylib, but none of the run paths dyld would search for them (/opt/a, /opt/b) leads there, so the app could not load them on " \
      "another computer. Fledge took /opt/c out of its run paths, because a run path that isn't relative to the file (@loader_path) leads " \
      "to a different folder on each computer the app goes to. Give the file a run path that does, such as @loader_path/../vendor and " \
      "@loader_path (install_name_tool -add_rpath), or build the gem so that it has one.",
      refusals.unreached("linked 1.0.0", "lib/ext.bundle", found)
  end
end
