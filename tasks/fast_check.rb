# frozen_string_literal: true

require "open3"
require_relative "lint_files"

# What the fast check before a push (bin/check, rake check;
# CONTRIBUTING.md, "Committing to the trunk") reads from git: the commits about to
# be pushed, the files they and the working tree change, which decide what
# it lints, and the files git neither tracks nor ignores, which it leaves
# out.
# The commits are those since the base: the commit named, or else where
# HEAD left its upstream, or else origin/trunk. With none of these
# known, nothing says which commits are about to be pushed, so the check
# stops and asks for the base instead of reading the last commit alone,
# which would pass a push whose earlier commits it never read.
class FastCheck
  # Raised for a base that names no commit, and when none is known.
  class Error < StandardError; end

  # The files that say what every file of lib/ is typed as: the
  # signatures, and Steep's configuration.
  SIGNED = %r{\A(?:sig/|Steepfile\z)}
  # Fledge's Ruby, which Steep checks and RBS parity compares with sig/.
  LIBRARY = %r{\Alib/.*\.rb\z}
  # The files that say what REUSE accepts of every other file.
  LICENSING = %r{(?:\A|/)REUSE\.toml\z|\ALICENSES/}
  # The files RDoc's coverage counts (Rakefile, RDoc::Task).
  DOCUMENTED = LintFiles::DOCUMENTED
  # The files that change what RuboCop asks of every file: its
  # configuration, and the lockfile that pins it and its plugins.
  RESTYLING = /\A(?:\.rubocop.*\.yml|Gemfile\.lock)\z/
  # The refs tried, in order, for a base no one names.
  BASES = %w[@{upstream} origin/trunk].freeze

  # A check of the repository at +root+, of the commits since +base+
  # (a commit or ref), or since BASES' first.
  def initialize(root:, base: nil)
    @root = root
    @named = base
  end

  # The commit the commits checked sit on. Raises Error when none is
  # named and BASES names none.
  def base
    @base ||= if @named
      merge_base(@named) or raise Error, "#{@named} names no commit"
    else
      BASES.lazy.filter_map { |ref| merge_base(ref) }.first or
        raise Error, "no base to check the commits since: this checkout has none of #{BASES.join(', ')}; pass the base, as bin/check BASE"
    end
  end

  # The commits checked, newest first.
  def commits
    @commits ||= git("rev-list", "#{base}..HEAD").split
  end

  # The files, relative to the root, that the commits checked and the
  # working tree change, sorted: those a change deletes, and a renamed
  # file's old path as well as its new one, since a check that reads a
  # file it no longer finds is one the change reaches. A file git doesn't
  # track is none of them (#untracked).
  def changed
    @changed ||= git("diff", "--name-only", "--no-renames", "-z", base).split("\0").sort
  end

  # What git neither tracks nor ignores, relative to the root: each file,
  # or in place of its files the folder, ending in "/", that git tracks
  # nothing in.
  def untracked
    @untracked ||= others("--directory", "--no-empty-directory")
  end

  # #changed, and each file git neither tracks nor ignores, which the
  # runtime proof chooses its checks by, since it builds what is in the
  # working tree.
  def changed_and_untracked
    (changed | others).sort
  end

  # The text of the file at +path+ as the base has it, or nil where the
  # base lacks it.
  def at_base(path) = text_at(base, path)

  # The text of the file at +path+ as the first commit that added +line+
  # to it wrote it, or nil where no commit did.
  def as_first_written(path, line)
    first = git("log", "--reverse", "--format=%H", "-S", line, "HEAD", "--", path).lines(chomp: true).first
    first && text_at(first, path)
  end

  # The changed files that are still there, for a lint that reads each.
  def present
    changed.select { |path| File.exist?(File.join(@root, path)) }
  end

  # Whether a change deletes or moves a file.
  def removed? = changed.size > present.size

  # Whether a change can break the types of files it doesn't touch.
  def signed? = touches?(SIGNED)

  # Whether a changed file is one of Fledge's Ruby.
  def library? = touches?(LIBRARY)

  # Whether a change can change what REUSE finds in files it doesn't touch.
  def relicensed? = touches?(LICENSING)

  # Whether a changed file is one RDoc's coverage counts.
  def documented? = touches?(DOCUMENTED)

  # Whether a change can change what RuboCop finds in files it does not
  # touch, so that RuboCop inspects every file.
  def restyled? = touches?(RESTYLING)

  # The changed files among +targets+, the files a lint reads.
  def among(targets)
    changed & targets
  end

  private def touches?(pattern)
    changed.any? { |path| path.match?(pattern) }
  end

  private def others(*) = git("ls-files", "--others", "--exclude-standard", "-z", *).split("\0")

  # Git's output comes in the computer's encoding, and the files are
  # UTF-8.
  private def text_at(commit, path) = git?("show", "#{commit}:#{path}")&.force_encoding(Encoding::UTF_8)

  private def merge_base(ref)
    git?("merge-base", ref, "HEAD")&.strip
  end

  private def git(*, stdin: nil)
    git?(*, stdin:) or raise Error, "git #{[*].join(' ')} failed in #{@root}"
  end

  private def git?(*, stdin: nil)
    out, _err, status = Open3.capture3("git", *, chdir: @root, stdin_data: stdin.to_s)
    out if status.success?
  end
end
