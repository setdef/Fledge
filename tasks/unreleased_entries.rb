# frozen_string_literal: true

# The entries a changelog lists under Unreleased, and which of its entries
# are new since an earlier commit, judged as Cutter judges what it would
# release (docs/explanation/versions.md of Cutter, "The release before it").
#
# An entry can be under a release's heading and be new: a run that
# releases tests the commit in which Cutter dated what it lists.
#
# Where Cutter can tell an entry reworded since the release from a new
# one, this counts it as new, so a plan made from it errs on the side of
# a release's checks. Cutter also counts an entry that a commit with code
# added under a section dated before, which this doesn't read: the check
# before a push refuses a change there (tasks/released_notes.rb).
class UnreleasedEntries
  # The name of the section whose entries no release has.
  UNRELEASED = "Unreleased"

  # A section's heading, with its name: UNRELEASED or a version.
  SECTION = /\A## \[([^\]]+)\]/

  # An entry: the +heading+ it is under, such as Removed, or nil before
  # the first one, and its first line.
  Entry = Data.define(:heading, :line) do
    # Whether it breaks something a user relies on: it says so, or it
    # takes something away.
    def breaking? = line.start_with?("**Breaking:**") || heading == "Removed"
  end

  # +changelog+ is the text of CHANGELOG.md.
  def initialize(changelog)
    @changelog = changelog
  end

  # Every entry under Unreleased, in order.
  def to_a = sections.fetch(UNRELEASED, [])

  # The entries under Unreleased, and under each release dated since
  # +earlier+, the UnreleasedEntries of an earlier commit, less those that
  # +earlier+ lists under Unreleased. An entry listed twice where +earlier+
  # lists it once is new once.
  def since(earlier)
    listed = sections.except(*(earlier.sections.keys - [UNRELEASED])).values.flatten
    earlier.to_a.each_with_object(listed) do |entry, left|
      at = left.index(entry)
      left.delete_at(at) if at
    end
  end

  # The entries of each section, by its name.
  protected def sections
    @sections ||= @changelog.split(/^(?=## )/).filter_map { |text| (name = text[SECTION, 1]) && [name, entries(text)] }.to_h
  end

  private def entries(section)
    heading = nil
    section.lines(chomp: true).filter_map do |line|
      case line
      when /\A### (.+)/ then (heading = $1.strip) && nil
      when /\A[-*+]\s+(\S.*)/ then Entry.new(heading:, line: $1)
      end
    end
  end
end
