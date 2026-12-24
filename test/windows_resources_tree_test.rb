# frozen_string_literal: true

require_relative "test_helper"
require "fledge/windows_resources/tree"

# Fledge::WindowsResources::Tree, a resource section's directories and data.
class WindowsResourcesTreeTest < Minitest::Test
  RVA = 0x2000

  # One resource is three directories of one entry each (types, IDs, and
  # languages), then its data entry, then its data on eight bytes.
  def test_a_section_holds_its_directories_then_its_data_entry_then_its_data
    section = tree([24, 1, 0x409] => "xml").section(RVA)

    directory = -> (id, target) { [0, 0, 0, 0, 0, 1].pack("VVvvvv") + [id, target].pack("VV") }
    expected = directory.call(24, 0x8000_0018) + directory.call(1, 0x8000_0030) + directory.call(0x409, 72) +
      [RVA + 88, 3, 0, 0].pack("VVVV") + "xml".b
    assert_equal expected, section
  end

  def test_a_section_is_read_back_and_each_resources_data_starts_on_eight_bytes
    leaves = { [3, 2, 0x409] => "second".b, [3, 1, 0x409] => "1".b, [3, 1, 0x411] => "ja".b, [16, 1, 0x409] => "version".b }

    section = tree(leaves).section(RVA)

    assert_equal leaves, read(section).leaves
    # Six directories of seven entries in all come before the data entries.
    addresses = 4.times.map { |index| section.unpack1("V", offset: (6 * 16) + (9 * 8) + (index * 16)) }
    assert_equal [0, 0, 0, 0], addresses.map { |address| (address - RVA) % 8 }
    assert_equal addresses.sort, addresses
  end

  # Windows searches a directory's entries by their ID, so they are in
  # order, whatever order the resources came in.
  def test_one_tree_gives_the_same_bytes_in_whatever_order_it_was_made
    leaves = { [16, 1, 0x409] => "v", [3, 2, 0x409] => "b", [3, 1, 0x409] => "a" }

    section = tree(leaves).section(RVA)

    assert_equal tree(leaves.to_a.reverse.to_h).section(RVA), section
    assert_equal [3, 16], [section.unpack1("V", offset: 16), section.unpack1("V", offset: 24)]
  end

  def test_replacing_takes_every_resource_of_each_type_given
    old = tree([3, 1, 0x409] => "old", [3, 2, 0x409] => "old", [24, 1, 0x409] => "xml")

    replaced = old.replace([3, 1, 0x409] => "new")

    assert_equal({ [24, 1, 0x409] => "xml", [3, 1, 0x409] => "new" }, replaced.leaves)
  end

  def test_a_named_resource_is_refused
    section = tree([24, 1, 0x409] => "xml").section(RVA)
    section[12, 2] = [1].pack("v")

    assert_refused "program.exe has a resource with a name, which Fledge can't rewrite", section
  end

  def test_a_tree_of_another_depth_is_refused
    section = tree([24, 1, 0x409] => "xml").section(RVA)
    shallow = section.dup.tap { |bytes| bytes[20, 4] = [72].pack("V") }
    deep = section.dup.tap { |bytes| bytes[68, 4] = [0x8000_0000].pack("V") }

    [shallow, deep].each { |bytes| assert_refused "program.exe's resources aren't a tree of types, IDs, and languages", bytes }
  end

  def test_resources_outside_the_section_are_refused
    section = tree([24, 1, 0x409] => "xml").section(RVA)
    past = section.dup.tap { |bytes| bytes[76, 4] = [99].pack("V") }
    before = section.dup.tap { |bytes| bytes[72, 4] = [RVA - 8].pack("V") }

    [past, before].each { |bytes| assert_refused "program.exe's resources point outside their section", bytes }
  end

  def test_data_may_lie_anywhere_from_the_sections_start
    section = tree([24, 1, 0x409] => "xml").section(RVA)
    section[72, 4] = [RVA].pack("V")

    assert_equal section.byteslice(0, 3), read(section).leaves.fetch([24, 1, 0x409])
  end

  def test_a_section_cut_inside_a_directory_is_refused
    section = tree([24, 1, 0x409] => "xml").section(RVA)

    assert_refused "program.exe's resources end inside a directory", section.byteslice(0, 14)
    assert_refused "program.exe's resources end inside a directory", section.byteslice(0, 20)
    assert_refused "program.exe's resources end past their section", section.byteslice(0, 2)
  end

  private def tree(leaves) = Fledge::WindowsResources::Tree.new(leaves)

  private def read(section) = Fledge::WindowsResources::Tree.read(section, rva: RVA, name: "program.exe")

  private def assert_refused(message, section)
    error = assert_raises(Fledge::Error) { read(section) }
    assert_equal message, error.message
  end
end
