# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/released_notes"

# The rule that a released version's notes stay as they were released
# (tasks/released_notes.rb), which the check before a push applies.
class ReleasedNotesTest < Minitest::Test
  UNRELEASED = "# Changelog\n\n## [Unreleased]\n\n"
  FIRST = "## [0.1.0] - 2026-01-01\n\n### Added\n\n- Builds apps.\n\n"
  LINKS = "[Unreleased]: https://example.test/compare/v0.1.0...HEAD\n[0.1.0]: https://example.test/v0.1.0\n"
  RELEASED = UNRELEASED + FIRST + LINKS
  CLAIMED = RELEASED.sub("Builds apps.", "Builds apps, and signs them.")

  # What is wrong with a changelog that was +before+ and is +after+, where
  # each section was +dated+ as that changelog has it.
  def problems(before, after, dated: before) = ReleasedNotes.check(before, after) { dated }

  def test_an_entry_written_into_a_released_section_is_refused_and_says_where_it_goes
    found = problems(RELEASED, CLAIMED)

    assert_equal 1, found.size
    assert_includes found.first, "CHANGELOG.md changes the notes of 0.1.0, which is released"
    assert_includes found.first, "## [Unreleased]"
  end

  def test_an_entry_under_unreleased_passes
    assert_empty problems(RELEASED, RELEASED.sub(UNRELEASED, "#{UNRELEASED}### Added\n\n- Signs apps.\n\n"))
  end

  def test_a_released_section_that_is_gone_or_dated_anew_is_refused
    assert_equal 1, problems(RELEASED, UNRELEASED + LINKS).size
    assert_equal 1, problems(RELEASED, RELEASED.sub("2026-01-01", "2026-01-02")).size
  end

  # Cutter moves the entries under a heading it dates, and writes the
  # release's link below the last section.
  def test_what_cutter_writes_to_record_a_release_passes
    before = RELEASED.sub(UNRELEASED, "#{UNRELEASED}### Added\n\n- Signs apps.\n\n")
    after = RELEASED.sub(UNRELEASED, "#{UNRELEASED}## [0.2.0] - 2026-02-01\n\n### Added\n\n- Signs apps.\n\n")
      .sub("v0.1.0...HEAD\n", "v0.2.0...HEAD\n[0.2.0]: https://example.test/v0.2.0\n")

    assert_empty problems(before, after)
  end

  def test_a_section_put_back_as_it_was_dated_passes
    assert_empty problems(CLAIMED, RELEASED, dated: RELEASED)
  end

  def test_a_release_marked_as_yanked_passes
    assert_empty problems(RELEASED, RELEASED.sub("2026-01-01", "2026-01-01 [YANKED]"))
  end
end
