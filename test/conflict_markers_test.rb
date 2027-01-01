# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/conflict_markers"
require "open3"
require "yaml"

# Which files have a merge conflict's markers left in them
# (tasks/conflict_markers.rb), in a repository of its own.
class ConflictMarkersTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)
  CONFLICT = "#{'<' * 7} HEAD\nours\n#{'=' * 7}\ntheirs\n#{'>' * 7} c94ba4c74\n".freeze

  def setup
    git("init", "-q")
    commit("a.md" => "one\n")
    @base = git("rev-parse", "HEAD").chomp
  end

  def git(*)
    out, status = Open3.capture2e("git", "-c", "user.name=T", "-c", "user.email=t@example.com", *)
    assert_predicate status, :success?, out
    out
  end

  def commit(files)
    files.each { |path, text| File.binwrite(path, text) }
    git("add", ".")
    git("commit", "-q", "--no-verify", "-m", "a commit")
  end

  # The file and the line of each marker found.
  def places(**) = ConflictMarkers.check(Dir.pwd, **).map { |problem| problem[/\A[^ ]+:\d+(?=: a marker of a merge conflict)/] }

  def test_each_marker_of_a_conflict_is_found_by_its_file_and_line
    commit("a.md" => "one\n#{CONFLICT}", "b.md" => "two\n")

    assert_equal %w[a.md:2 a.md:4 a.md:6], places(since: @base)
  end

  def test_a_marker_that_was_there_before_is_found_only_in_a_check_of_every_line
    commit("a.md" => CONFLICT)
    before = git("rev-parse", "HEAD").chomp
    commit("a.md" => "#{CONFLICT}two\n")

    assert_empty places(since: before)
    assert_equal %w[a.md:1 a.md:3 a.md:5], places
  end

  def test_only_the_files_named_are_read
    commit("a.md" => CONFLICT, "b.md" => CONFLICT)

    assert_equal %w[b.md:1 b.md:3 b.md:5], places(paths: %w[b.md])
  end

  # Git reports whitespace with the markers.
  def test_trailing_whitespace_is_no_marker
    commit("a.md" => "two  \n")

    assert_empty places(since: @base)
  end

  def test_a_file_that_git_takes_for_binary_is_not_read
    commit("a.bin" => "\0#{CONFLICT}")

    assert_empty places(since: @base)
  end

  def test_a_file_with_another_size_of_marker_in_gitattributes_can_have_these
    commit("a.md" => CONFLICT, ".gitattributes" => "/a.md conflict-marker-size=32\n")

    assert_empty places(since: @base)
  end

  def test_a_commit_that_git_does_not_know_raises
    assert_raises(RuntimeError) { places(since: "1" * 40) }
  end

  # Cutter runs its record-command once it has dated the changelog, and
  # commits nothing when the command fails.
  def test_cutters_command_fails_for_a_changelog_with_a_marker
    command = YAML.safe_load_file(File.join(ROOT, ".config/cutter.yml")).fetch("record-command")

    assert_equal 'ruby tasks/conflict_markers.rb "$CUTTER_CHANGELOG"', command
    assert run_on("CHANGELOG.md" => "fine\n").last.success?
    printed, status = run_on("CHANGELOG.md" => CONFLICT)
    refute_predicate status, :success?
    assert_includes printed, "CHANGELOG.md:1: "
  end

  private def run_on(files)
    commit(files)
    Open3.capture2e(RbConfig.ruby, File.join(ROOT, "tasks/conflict_markers.rb"), "CHANGELOG.md")
  end
end
