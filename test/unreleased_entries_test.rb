# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/unreleased_entries"

# Which entries of a changelog are new since an earlier commit's
# (tasks/unreleased_entries.rb).
class UnreleasedEntriesTest < Minitest::Test
  DATED = "## [0.1.0] - 2026-01-01\n\n### Added\n\n- Old.\n"

  def test_an_entry_is_its_heading_and_its_first_line
    entries = entries("- Loose.\n\n### Added\n\n- One.\n  More of one.\n\n### Fixed\n\n* Two.\n").to_a

    assert_equal [[nil, "Loose."], ["Added", "One."], ["Fixed", "Two."]], entries.map { |entry| [entry.heading, entry.line] }
  end

  def test_a_changelog_with_no_unreleased_section_lists_nothing
    assert_empty UnreleasedEntries.new("").to_a
    assert_empty UnreleasedEntries.new("# Changelog\n\n#{DATED}").to_a
  end

  def test_the_section_may_be_the_changelogs_last
    assert_equal ["One."], UnreleasedEntries.new("## [Unreleased]\n\n### Added\n\n- One.\n").to_a.map(&:line)
  end

  def test_a_marked_entry_and_one_under_removed_are_breaking
    assert_equal [true, false, true], entries("### Added\n\n- **Breaking:** One.\n- Two.\n\n### Removed\n\n- Three.\n").to_a.map(&:breaking?)
  end

  # Markdown takes spaces and tabs between a list's mark and its text.
  def test_the_spaces_after_an_entrys_dash_change_nothing
    spaced = entries("### Changed\n\n-  **Breaking:** One.\n-\t**Breaking:** Two.\n-    Three.\n")

    assert_equal [true, true, false], spaced.to_a.map(&:breaking?)
    assert_empty spaced.since(entries("### Changed\n\n- **Breaking:** One.\n- **Breaking:** Two.\n- Three.\n"))
  end

  def test_the_new_entries_are_those_the_earlier_changelog_lacks
    earlier = entries("### Added\n\n- One.\n")

    assert_equal ["Two."], entries("### Added\n\n- Two.\n- One.\n").since(earlier).map(&:line)
    assert_empty entries("").since(earlier)
  end

  def test_an_entry_listed_again_is_new_once
    earlier = entries("### Changed\n\n- Update dependencies.\n")

    assert_equal 1, entries("### Changed\n\n- Update dependencies.\n- Update dependencies.\n").since(earlier).size
  end

  # Cutter moved what the release listed under its heading, so the same
  # words are there for another change.
  def test_after_a_release_is_dated_every_entry_is_new
    earlier = entries("### Changed\n\n- Update dependencies.\n")
    later = entries("### Changed\n\n- Update dependencies.\n", dated: "## [0.2.0] - 2026-02-01\n\n### Changed\n\n- Update dependencies.\n\n#{DATED}")

    assert_equal ["Update dependencies."], later.since(earlier).map(&:line)
  end

  # A run that releases tests the commit in which Cutter dated what it
  # lists, where nothing is left under Unreleased.
  def test_what_a_release_dated_since_lists_is_new
    later = entries("", dated: "## [0.2.0] - 2026-02-01\n\n### Removed\n\n- Two.\n\n#{DATED}")

    assert_equal [["Two.", true]], later.since(entries("")).map { |entry| [entry.line, entry.breaking?] }
    assert_empty later.since(entries("### Removed\n\n- Two.\n"))
    assert_empty later.since(later)
  end

  # Cutter copies the section of a fix for an older version into trunk's
  # changelog.
  def test_what_a_release_of_an_older_version_lists_is_not_new
    trunk = "## [0.2.0] - 2026-02-01\n\n### Added\n\n- Two.\n\n"
    fix = "## [0.1.1] - 2026-02-02\n\n### Fixed\n\n- Three.\n\n"
    earlier = entries("", dated: "#{trunk}#{DATED}")

    assert_empty entries("", dated: "#{trunk}#{fix}#{DATED}").since(earlier)
    assert_empty entries("", dated: "#{fix}#{trunk}#{DATED}").since(earlier)
    assert_equal ["Three."], entries("", dated: "#{fix}#{DATED}").since(entries("")).map(&:line)
  end

  # 0.10.0 comes after 0.9.0, though not in the order of their text.
  def test_a_later_version_is_told_by_its_numbers
    later = entries("", dated: "## [0.10.0] - 2026-02-01\n\n### Added\n\n- Ten.\n\n## [0.9.0] - 2026-01-01\n")

    assert_equal ["Ten."], later.since(entries("", dated: "## [0.9.0] - 2026-01-01\n")).map(&:line)
  end

  def test_the_mark_of_a_yanked_release_makes_none_of_its_entries_new
    yanked = entries("", dated: DATED.sub("2026-01-01", "2026-01-01 [YANKED]"))

    assert_empty yanked.since(entries(""))
  end

  private def entries(unreleased, dated: DATED) = UnreleasedEntries.new("# Changelog\n\n## [Unreleased]\n\n#{unreleased}\n#{dated}")
end
