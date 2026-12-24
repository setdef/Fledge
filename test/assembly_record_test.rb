# frozen_string_literal: true

require_relative "test_helper"

# What a build notes of an app's files, by their paths in its folder.
class AssemblyRecordTest < Minitest::Test
  def test_an_entry_is_noted_by_its_path_in_the_apps_folder_without_its_content
    record = Fledge::Assembly::Record.new("/dist/App")

    record.note("/dist/App", [Fledge::Entry.file("run", "#!", mode: 0o755)])
    record.note("/dist/App/App.app/Contents", [Fledge::Entry.symlink("MacOS/lib", "lib")])

    assert_equal [["run", "run", :file, 0o755, ""], ["App.app/Contents/MacOS/lib", "App.app/Contents/MacOS/lib", :symlink, 0o777, ""]],
      record.to_h.map { |path, entry| [path, entry.path, entry.type, entry.mode, entry.content] }
  end

  def test_what_it_hands_out_is_the_callers_to_change
    record = Fledge::Assembly::Record.new("/dist/App")
    record.note("/dist/App", [Fledge::Entry.directory("app")])

    record.to_h.clear

    assert_equal ["app"], record.to_h.keys
  end
end
