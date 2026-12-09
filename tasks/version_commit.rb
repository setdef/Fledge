# frozen_string_literal: true

require "open3"
require_relative "ci_runs"

# Whether a commit is Cutter's version commit, whose run of ci.yml has
# nothing new to prove.
#
# Cutter writes a release's version into the files that state it in a
# commit of its own, and that commit's run releases it. The commit differs
# from its parent in the version alone, and its parent's run passed every
# job, or Cutter would not have written it on that run's say. So the jobs
# that only check the commit repeat what the parent's run showed, and ci.yml
# skips their steps there, building only the files the release publishes,
# which carry the version.
#
#   ruby tasks/version_commit.rb proven COMMIT
#
# exits 0, printing the parent's run, when COMMIT writes a version and
# nothing else, and the parent's run passed every job; a parent that is a
# licensing record's commit (VersionCommit#proving) is proven by the run
# of the commit before the records. It exits 1 and says
# why on standard error when either cannot be told, so that ci.yml runs in
# full. It reads what tasks/ci_runs.rb does.
class VersionCommit
  # The subject of Cutter's version commit, with the version it writes.
  SUBJECT = /\Achore: write v(\d+\.\d+\.\d+) into the version files\z/

  # The file that holds Fledge's version.
  VERSION_FILE = "lib/fledge/version.rb"

  # How long the parent's run may take to finish, since Cutter's release
  # job, which writes the commit, is still running when the commit's run
  # starts, and how often to look.
  WAIT = 15 * 60
  INTERVAL = 15

  # The files of a licensing record's commit, which
  # .github/scripts/licensing-record.sh pushes onto trunk's tip after a
  # passing run, and the trailer it names the audited commit in. Cutter
  # writes its version commit on the tip as it stands, so a record's
  # commit can sit between the version commit and the commit whose run
  # Cutter released from; it changes no file a check reads but the record
  # itself, which every run writes again.
  RECORD_FILES = %w[docs/reference/licensing.md runtime/audited.yml].freeze
  RECORD_TRAILER = "Audited-commit"

  # How many commits ci.yml's plan job checks out: the version commit,
  # its parent, and the records it can step past. A version commit on
  # more records than that finds the last of them, which has no run, and
  # its run does all its work.
  HISTORY = 10

  # Whether the unified +diff+ (git diff -U0) only replaces +from+ with +to+
  # on the lines it changes, and adds, deletes, renames, and changes the mode
  # of no file.
  def self.renumbers?(diff, from:, to:)
    removed = []
    added = []
    header = false
    diff.each_line(chomp: true) do |line|
      if line.start_with?("diff --git ") then header = true
      elsif header && line.start_with?("index ", "--- ", "+++ ") then next
      elsif line.start_with?("@@ ") then header = false
      elsif header then return false
      elsif line.start_with?("-") then removed << line[1..]
      elsif line.start_with?("+") then added << line[1..]
      else return false
      end
    end
    !removed.empty? && removed.map { |line| line.gsub(from, to) } == added
  end

  # Why +shown+, what <tt>git show -U0 --format=%P%n%s</tt> prints for a
  # commit, is not a version commit; nil when it is one.
  def self.refusal(shown)
    parents, subject, diff = shown.split("\n", 3)
    diff = diff.to_s
    written = SUBJECT.match(subject)&.captures&.first
    return "its subject is #{subject.inspect}, not a version commit's" unless written
    return "it has #{parents.split.size} parents, and a version commit has one" unless parents.split.size == 1

    from = diff[/^-\s*VERSION = "([^"]+)"/, 1]
    to = diff[/^\+\s*VERSION = "([^"]+)"/, 1]
    return "its #{VERSION_FILE} changes from #{from.inspect} to #{to.inspect}, not to #{written}" unless to == written && from != to

    "it changes more than #{from} to #{to}" unless renumbers?(diff.sub(/\A\n/, ""), from:, to:)
  end

  # +dir+ is a checkout that has +commit+ and its parent.
  def initialize(commit, dir: ".")
    @commit = commit
    @dir = dir
  end

  # The commit's parent.
  def parent
    shown.split("\n", 2).first.strip
  end

  # The commit whose run proves this one: its parent, or, past the
  # licensing records on it, the first commit that is none.
  def proving
    commit = parent
    commit = parents(commit).first while record?(commit)
    commit
  end

  # Why the commit is not a version commit, or nil when it is one.
  def refusal
    reason = self.class.refusal(shown)
    "#{@commit} is not a version commit: #{reason}" if reason
  end

  # The parent's run, once it has finished with every job passed, waiting
  # up to +wait+ seconds for it; nil with the reason in +refusals+ when it
  # did not. +runs+ is a CIRuns, and +sleeper+ answers sleep.
  def proven_by(runs, wait: WAIT, interval: INTERVAL, sleeper: Kernel.method(:sleep), refusals: [])
    deadline = wait
    begin
      runs.green(proving, skipped: false)
    rescue CIRuns::Unfinished => e
      if deadline.positive?
        sleeper.call(interval)
        deadline -= interval
        retry
      end
      refusals << "#{e.message}, after waiting #{wait} seconds"
      nil
    rescue CIRuns::Error => e
      refusals << e.message
      nil
    end
  end

  # Whether +commit+ is a licensing record's: one parent in the history
  # checked out, the trailer, and no file changed but the record's. The
  # last commit of a shallow history shows no parent, so the walk ends
  # there.
  private def record?(commit)
    return false unless parents(commit).size == 1
    return false if git("log", "-1", "--format=%(trailers:key=#{RECORD_TRAILER},valueonly)", commit).strip.empty?

    changed = git("diff-tree", "--no-commit-id", "--name-only", "-r", "--no-renames", commit).lines(chomp: true)
    !changed.empty? && (changed - RECORD_FILES).empty?
  end

  private def parents(commit) = git("log", "-1", "--format=%P", commit).split

  private def shown
    @shown ||= git("show", "-U0", "--no-color", "--no-ext-diff", "--no-renames", "--format=%P%n%s", @commit)
  end

  private def git(*arguments)
    out, error, status = Open3.capture3("git", "-C", @dir, *arguments)
    raise "git #{arguments.join(' ')} failed: #{error}" unless status.success?

    out
  end
end

if $PROGRAM_NAME == __FILE__
  command, commit = ARGV
  abort "usage: ruby tasks/version_commit.rb proven COMMIT" unless command == "proven" && commit
  version = VersionCommit.new(commit)
  runs = CIRuns.new(repository: ENV.fetch("GITHUB_REPOSITORY"), token: ENV["GH_TOKEN"] || ENV.fetch("GITHUB_TOKEN"),
    api: ENV.fetch("GITHUB_API_URL", "https://api.github.com"))
  refusals = [version.refusal].compact
  run = version.proven_by(runs, refusals:) if refusals.empty?
  if run
    puts run
  else
    warn refusals.join("; ")
    exit 1
  end
end
