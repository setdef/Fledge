# frozen_string_literal: true

require "open3"

# The lines that Git writes around the two sides of a merge conflict, left
# in a file. Git finds them (git diff --check), in each file it treats as
# text, by the length that the file's conflict-marker-size attribute gives,
# which is how a file that has to hold such a line can: with another length
# in .gitattributes. Git also reports whitespace there, which this leaves
# to the linters.
#
#   ruby tasks/conflict_markers.rb [PATH...]
#
# fails when a tracked file, or one of those at PATH, has such a line.
# Cutter runs it on the changelog before it commits a release
# (.config/cutter.yml).
module ConflictMarkers
  # What Git prints for a marker, after the file and the line.
  FOUND = /\A(.+:\d+): leftover conflict marker$/

  # What is wrong with the repository at +root+, one sentence for each
  # marker in the lines added since the commit +since+, or in every line,
  # of the files at +paths+, or of all that git tracks.
  def self.check(root, since: nil, paths: [])
    diff(root, since || nothing(root), paths).lines.filter_map do |line|
      place = line[FOUND, 1] and
        "#{place}: a marker of a merge conflict. Resolve the conflict and delete its markers. " \
          "For a file that is meant to have this line, set conflict-marker-size in .gitattributes."
    end
  end

  # git diff --check exits with 2 when it finds something.
  private_class_method def self.diff(root, since, paths)
    out, err, status = Open3.capture3("git", "diff", "--check", "--no-ext-diff", "--no-renames", since, "--", *paths, chdir: root)
    raise "git diff --check failed in #{root}: #{err}" unless [0, 2].include?(status.exitstatus)

    out.force_encoding(Encoding::UTF_8).scrub
  end

  # The tree with no files in it, which every line of a file is new to.
  private_class_method def self.nothing(root)
    Open3.capture2("git", "hash-object", "-t", "tree", "--stdin", chdir: root, stdin_data: "").first.chomp
  end
end

if $PROGRAM_NAME == __FILE__
  problems = ConflictMarkers.check(Dir.pwd, paths: ARGV)
  abort problems.join("\n") unless problems.empty?
end
