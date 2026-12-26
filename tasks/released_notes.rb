# frozen_string_literal: true

# The rule that the notes of a released version stay as they were released
# (CONTRIBUTING.md, "Writing things down"), which the check before a push
# (tasks/check.rake) applies to CHANGELOG.md. A commit can change a dated
# section without meaning to: a rebase onto the commit in which Cutter dates
# a release moves an entry written under Unreleased into that section.
module ReleasedNotes
  # The changelog, relative to the repository.
  CHANGELOG = "CHANGELOG.md"
  # The line of a release's link, which Cutter writes below the last
  # section, and which belongs to none.
  LINK = /\A\[[^\]]+\]: /

  # What is wrong with a change of the changelog's text from +before+ to
  # +after+, one sentence for each released version whose notes it changes.
  # A section put back as the commit that dated it wrote it is no problem:
  # the block answers that commit's changelog for a version, or nil.
  def self.check(before, after)
    now = sections(after)
    sections(before).filter_map do |version, notes|
      next if now[version] == notes || (now[version] && now[version] == sections(yield(version).to_s)[version])

      "#{CHANGELOG} changes the notes of #{version}, which is released: leave its section as it was released, " \
        "and write the entry under ## [Unreleased]."
    end
  end

  # Each dated section of the changelog +text+, by its version, without the
  # mark of a yanked release, which says nothing of what the release holds.
  private_class_method def self.sections(text)
    text.each_line.grep_v(LINK).join.split(/^(?=## )/).filter_map do |section|
      version = section[/\A## \[(\d[^\]]*)\]/, 1]
      [version, section.sub(/\A(## [^\n]*?) \[YANKED\]$/, '\1').strip] if version
    end.to_h
  end
end
