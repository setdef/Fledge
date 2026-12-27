# frozen_string_literal: true

# The entries a changelog lists under Unreleased, and which of them are
# new since an earlier commit, judged as Cutter judges what it would release
# (docs/explanation/versions.md of Cutter, "The release before it").
#
# Where Cutter can tell an entry reworded since the release from a new
# one, this counts it as new, so a plan made from it errs on the side of
# a release's checks. Cutter also counts an entry that a commit with code
# added under a dated section, which this doesn't read: the check before
# a push refuses a change there (tasks/released_notes.rb).
class UnreleasedEntries
  # The section, up to the next release's heading.
  SECTION = /^## \[Unreleased\]\n(.*?)(?=^## |\z)/m

  # The heading of a dated release.
  RELEASE = /^## \[\d.*$/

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
  def to_a
    heading = nil
    (@changelog[SECTION, 1] || "").lines(chomp: true).filter_map do |line|
      case line
      when /\A### (.+)/ then (heading = $1.strip) && nil
      when /\A[-*+]\s+(\S.*)/ then Entry.new(heading:, line: $1)
      end
    end
  end

  # The entries that +earlier+, the UnreleasedEntries of an earlier
  # commit, lacks. An entry listed twice where +earlier+ lists it once is
  # new once. When a release was dated since, what was listed then went
  # under its heading, and every entry is new, whatever it says.
  def since(earlier)
    return to_a unless (releases - earlier.releases).empty?

    earlier.to_a.each_with_object(to_a) do |entry, left|
      at = left.index(entry)
      left.delete_at(at) if at
    end
  end

  # The headings of the releases dated so far.
  protected def releases = @changelog.scan(RELEASE)
end
