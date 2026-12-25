# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/fledge/mobile_project"

# What goes into an iOS project's Ruby root, which has to survive a copy to
# a Mac: links listed and not written, and no two paths that a Mac's usual
# disk would keep one file for.
class IOSEntriesTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    @entries = Fledge::MobileProject::IOSEntries.new
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_a_link_is_listed_and_not_written
    write(Fledge::Entry.directory("app"), Fledge::Entry.symlink("app/current", "..\\v2"))

    @entries.write_links(@dir)

    refute File.exist?(File.join(@dir, "app/current"))
    assert @entries.link?("app/current")
    assert_equal "app/current\t../v2\n", File.binread(File.join(@dir, "fledge.symlinks"))
  end

  def test_a_link_that_is_forgotten_leaves_the_list
    write(Fledge::Entry.symlink("app/a.bundle", "b.bundle"))
    @entries.forget("app/a.bundle")

    @entries.write_links(@dir)

    assert_equal "", File.binread(File.join(@dir, "fledge.symlinks"))
  end

  def test_nothing_is_written_through_a_listed_link
    write(Fledge::Entry.symlink("app/current", "v2"))

    error = assert_raises(Fledge::Error) { write(Fledge::Entry.file("app/current/main.rb", "")) }

    assert_equal "\"app/current/main.rb\" would be written through the symlink app/current", error.message
    assert_equal ["app/current", nil], [@entries.linked_above("app/current/x"), @entries.linked_above("app/current")]
  end

  def test_two_paths_that_differ_only_in_case_or_unicode_form_are_refused
    { "Foo.rb" => "foo.rb", "app/Lib/a.rb" => "app/lib/b.rb", "caf\u00e9" => "cafe\u0301" }.each do |first, second|
      entries = Fledge::MobileProject::IOSEntries.new
      entries.write(Fledge::Entry.file(first, ""), File.join(@dir, "one"))

      error = assert_raises(Fledge::Error, second) { entries.write(Fledge::Entry.file(second, ""), File.join(@dir, "two")) }

      assert_match(/differ only in case or in the form of their Unicode/, error.message)
    end
  end

  def test_a_folder_and_what_it_holds_may_be_written_after_it
    write(Fledge::Entry.directory("app"), Fledge::Entry.directory("app/lib"), Fledge::Entry.file("app/lib/a.rb", "1\n"))

    assert_equal "1\n", File.read(File.join(@dir, "app/lib/a.rb"))
  end

  def test_a_link_the_list_cant_hold_is_refused
    ["a\tb", "a\nb"].each do |target|
      assert_raises(Fledge::Error) { write(Fledge::Entry.symlink("app/current", target)) }
    end
  end

  private def write(*entries)
    entries.each { |entry| @entries.write(entry, @dir) }
  end
end
