# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/git_repos"
require_relative "../tasks/version_commit"
require "yaml"

# How ci.yml tells that a run proves nothing its parent's run did not:
# Cutter's version commit, which writes a release's version and nothing
# else, on a parent whose run passed every job.
class VersionCommitTest < Minitest::Test
  PARENT = "a" * 40

  # What git show -U0 --format=%P%n%s prints for a commit that writes
  # +version+ into each of +changes+, a file mapped to its lines before
  # and after.
  def shown(subject, changes, parents: PARENT)
    diffs = changes.map do |path, (before, after)|
      "diff --git a/#{path} b/#{path}\nindex 1..2 100644\n--- a/#{path}\n+++ b/#{path}\n@@ -1 +1 @@\n-#{before}\n+#{after}\n"
    end
    "#{parents}\n#{subject}\n\n#{diffs.join}"
  end

  WRITES = "chore: write v0.17.1 into the version files"
  VERSION = ["VERSION = \"0.17.0\"", "VERSION = \"0.17.1\""].freeze

  def test_a_commit_that_replaces_the_version_on_the_lines_that_state_it_is_one
    changes = { "lib/fledge/version.rb" => VERSION, "Gemfile.lock" => ["    fledge (0.17.0)", "    fledge (0.17.1)"] }

    assert_nil VersionCommit.refusal(shown(WRITES, changes))
  end

  def test_another_subject_is_refused
    assert_includes VersionCommit.refusal(shown("chore: bump the version", { "lib/fledge/version.rb" => VERSION })), "its subject is"
  end

  def test_a_subject_that_names_a_version_the_file_does_not_state_is_refused
    refusal = VersionCommit.refusal(shown("chore: write v0.17.2 into the version files", { "lib/fledge/version.rb" => VERSION }))

    assert_includes refusal, "not to 0.17.2"
  end

  def test_a_commit_that_leaves_the_version_alone_or_has_no_changes_is_refused
    assert_includes VersionCommit.refusal(shown(WRITES, { "README.md" => %w[a b] })), "not to 0.17.1"
    assert_includes VersionCommit.refusal("#{PARENT}\n#{WRITES}\n"), "not to 0.17.1"
  end

  def test_a_merge_is_refused
    assert_includes VersionCommit.refusal(shown(WRITES, { "lib/fledge/version.rb" => VERSION }, parents: "#{PARENT} #{PARENT}")), "2 parents"
  end

  def test_a_change_beyond_the_version_is_refused
    changes = { "lib/fledge/version.rb" => VERSION, "README.md" => ["unchanged", "changed"] }

    assert_equal "it changes more than 0.17.0 to 0.17.1", VersionCommit.refusal(shown(WRITES, changes))
  end

  def test_a_dependency_moved_on_the_line_of_a_version_commit_is_refused
    changes = { "lib/fledge/version.rb" => VERSION, "Gemfile.lock" => ["    rake (13.0.0)", "    rake (13.0.1)"] }

    assert_equal "it changes more than 0.17.0 to 0.17.1", VersionCommit.refusal(shown(WRITES, changes))
  end

  def test_the_commit_git_shows_is_read_as_a_version_commit
    Dir.mktmpdir do |dir|
      write(dir, "lib/fledge/version.rb", "VERSION = \"0.17.0\"\n")
      write(dir, "README.md", "unchanged\n")
      FakeRepo.git(dir, "init", "--quiet", "--initial-branch=trunk")
      FakeRepo.git(dir, "add", ".")
      FakeRepo.git(dir, "-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "--quiet", "-m", "A commit")
      first = FakeRepo.git(dir, "rev-parse", "HEAD").strip
      write(dir, "lib/fledge/version.rb", "VERSION = \"0.17.1\"\n")
      FakeRepo.git(dir, "-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "--quiet", "-a", "-m", WRITES)
      version = VersionCommit.new("HEAD", dir:)

      assert_nil version.refusal
      assert_equal first, version.parent

      write(dir, "empty", "")
      FakeRepo.git(dir, "add", ".")
      FakeRepo.git(dir, "-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "--quiet", "-m", "chore: write v0.17.2 into the version files")

      assert_includes VersionCommit.new("HEAD", dir:).refusal, "is not a version commit"
    end
  end

  # licensing-record.yml can push the licensing record onto trunk's tip
  # after a passing run, and Cutter writes its version commit on the tip
  # as it stands, so the run that proves a version commit can be the one
  # of the commit before such records, which change no check's files.
  def test_the_run_that_proves_it_is_the_one_before_the_licensing_records_under_it
    Dir.mktmpdir do |dir|
      ran = commit(dir, "fix: something", "lib/fledge/version.rb" => "VERSION = \"0.17.0\"\n", "README.md" => "a\n")
      commit(dir, record_message(ran), RECORD)
      commit(dir, record_message(ran), RECORD.transform_values { |text| "#{text}again\n" })
      commit(dir, WRITES, "lib/fledge/version.rb" => "VERSION = \"0.17.1\"\n")

      assert_equal ran, VersionCommit.new("HEAD", dir:).proving
    end
  end

  # A commit that changes another file, or that licensing-record.yml did
  # not write, is no record, and its own run proves the version commit.
  def test_a_commit_that_is_no_licensing_record_proves_it_with_its_own_run
    Dir.mktmpdir do |dir|
      ran = commit(dir, "fix: something", "lib/fledge/version.rb" => "VERSION = \"0.17.0\"\n", "README.md" => "a\n")
      wider = commit(dir, record_message(ran), RECORD.merge("README.md" => "b\n"))
      commit(dir, WRITES, "lib/fledge/version.rb" => "VERSION = \"0.17.1\"\n")

      assert_equal wider, VersionCommit.new("HEAD", dir:).proving

      untold = commit(dir, "docs(licensing): by hand", RECORD.transform_values { |text| "#{text}by hand\n" })
      commit(dir, "chore: write v0.17.2 into the version files", "lib/fledge/version.rb" => "VERSION = \"0.17.2\"\n")

      assert_equal untold, VersionCommit.new("HEAD", dir:).proving
    end
  end

  # The plan job's checkout holds the history the walk past records
  # reads; a version commit on more records than that runs in full.
  def test_the_plan_job_checks_out_the_history_the_walk_reads
    ci = YAML.load_file(File.expand_path("../.github/workflows/ci.yml", __dir__), aliases: true)
    checkout = ci.dig("jobs", "plan", "steps").find { |step| step["uses"].to_s.start_with?("actions/checkout@") }

    assert_equal VersionCommit::HISTORY, checkout.dig("with", "fetch-depth")
  end

  def test_renumbers_reads_a_diff_by_its_changed_lines
    diff = "diff --git a/a b/a\nindex 1..2 100644\n--- a/a\n+++ b/a\n@@ -1 +1 @@\n-x 1.0.0\n+x 1.0.1\n"

    assert VersionCommit.renumbers?(diff, from: "1.0.0", to: "1.0.1")
    refute VersionCommit.renumbers?(diff, from: "1.0.0", to: "1.0.2")
    refute VersionCommit.renumbers?("", from: "1.0.0", to: "1.0.1")
    refute VersionCommit.renumbers?(diff.sub("index 1..2 100644\n", "new file mode 100644\n"), from: "1.0.0", to: "1.0.1")
    refute VersionCommit.renumbers?("#{diff}\\ No newline at end of file\n", from: "1.0.0", to: "1.0.1")
  end

  def test_the_parents_run_proves_it_once_it_has_finished_with_every_job_passed
    runs = FakeRuns.new([CIRuns::Unfinished.new("in progress"), CIRuns::Unfinished.new("in progress"), 99])
    slept = []

    assert_equal 99, version_commit.proven_by(runs, interval: 5, sleeper: slept.method(:push))
    assert_equal [5, 5], slept
    assert_equal [[PARENT, false]] * 3, runs.asked
  end

  def test_a_parents_run_that_never_finishes_or_failed_proves_nothing
    refusals = []
    slow = FakeRuns.new([CIRuns::Unfinished.new("in progress")] * 10)

    assert_nil version_commit.proven_by(slow, wait: 20, interval: 10, sleeper: -> (_) {}, refusals:)
    assert_equal 3, slow.asked.size
    assert_includes refusals.last, "after waiting 20 seconds"

    assert_nil version_commit.proven_by(FakeRuns.new([CIRuns::NotGreen.new("Test: failure")]), sleeper: -> (_) { flunk }, refusals:)
    assert_nil version_commit.proven_by(FakeRuns.new([CIRuns::Error.new("GitHub answered 502")]), sleeper: -> (_) { flunk }, refusals:)
    assert_equal ["Test: failure", "GitHub answered 502"], refusals.last(2)
  end

  # Answers each call with the next of +answers+: a run's ID, or an error to raise.
  class FakeRuns
    attr_reader :asked

    def initialize(answers)
      @answers = answers
      @asked = []
    end

    def green(commit, skipped:)
      @asked << [commit, skipped]
      answer = @answers.shift
      raise answer if answer.is_a?(Exception)

      answer
    end
  end

  private def version_commit
    VersionCommit.new("HEAD").tap { |version| version.define_singleton_method(:proving) { PARENT } }
  end

  # The two files of the licensing record, as a record commit writes them.
  RECORD = { "runtime/audited.yml" => "record\n", "docs/reference/licensing.md" => "page\n" }.freeze

  # A message as licensing-record.sh writes it, for a run of +ran+.
  private def record_message(ran)
    "docs(licensing): write the licensing record from run 42's runtimes\n\n" \
      "Audited-commit: #{ran}\nLicensing-run: https://github.com/setdef/Fledge/actions/runs/42\nProvenance: requested\n"
  end

  # Commits +files+, a path mapped to its text, in a repository at +dir+
  # that it makes when there is none, and answers the commit.
  private def commit(dir, message, files)
    FakeRepo.git(dir, "init", "--quiet", "--initial-branch=trunk") unless File.directory?(File.join(dir, ".git"))
    files.each { |path, text| write(dir, path, text) }
    FakeRepo.git(dir, "add", ".")
    FakeRepo.git(dir, "-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "--quiet", "-m", message)
    FakeRepo.git(dir, "rev-parse", "HEAD").strip
  end

  private def write(dir, path, content)
    FileUtils.mkdir_p(File.dirname(File.join(dir, path)))
    File.write(File.join(dir, path), content)
  end
end
