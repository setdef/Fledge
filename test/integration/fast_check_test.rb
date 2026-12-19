# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../../tasks/fast_check"
require_relative "../../tasks/lint_files"
require "open3"

# What the fast check before a push (bin/check, tasks/fast_check.rb)
# reads from a real repository that git makes: the commits about to be
# pushed, and the files they and the working tree change.
class FastCheckTest < Minitest::Test
  FOOTER = "Co-Authored-By: Claude <noreply@anthropic.com>"

  def setup
    @root = Dir.mktmpdir
    git("init", "--quiet", "--initial-branch=trunk")
    write("README.md" => "hello\n", "sig/old.rbs" => "class Old\nend\n", "gone.rb" => "1\n")
    @base = commit("docs: start\n\n#{FOOTER}\n")
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def git(*)
    out, err, status = Open3.capture3("git", "-c", "user.name=Fledge", "-c", "user.email=fledge@example.com", *, chdir: @root)
    assert_predicate status, :success?, err
    out
  end

  def write(files)
    files.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(@root, path)))
      File.write(File.join(@root, path), content)
    end
  end

  def commit(message)
    git("add", "--all")
    git("commit", "--quiet", "--allow-empty", "-m", message)
    git("rev-parse", "HEAD").strip
  end

  # Two commits on origin/trunk's tip, with nothing in their messages but
  # a footer.
  def two_commits
    git("update-ref", "refs/remotes/origin/trunk", @base)
    write("lib/new.rb" => "1\n")
    File.delete(File.join(@root, "gone.rb"))
    first = commit("feat(lib): add new\n\nWhy.\n\n#{FOOTER}\n")
    write("README.md" => "hello again\n")
    second = commit("docs: say hello again\n\nWhy.\n")
    [first, second]
  end

  def test_the_commits_since_origin_trunk_are_the_ones_checked
    first, second = two_commits
    check = FastCheck.new(root: @root)

    assert_equal [@base, [second, first]], [check.base, check.commits]
  end

  def test_the_files_changed_since_the_base_and_in_the_working_tree_are_linted
    two_commits
    write("sig/old.rbs" => "class Old\n  def x: () -> void\nend\n")
    check = FastCheck.new(root: @root)

    assert_equal %w[README.md gone.rb lib/new.rb sig/old.rbs], check.changed
    assert_predicate check, :typed?
    assert_predicate check, :documented?
    refute_predicate check, :restyled?
    assert_equal %w[lib/new.rb], check.among(%w[lib/new.rb Rakefile])
  end

  # A change that deletes a file, or moves one, touches the file's old
  # path as much as its new one, so a check that reads the old path is
  # one the change reaches; what is lint is only the files still there.
  def test_a_deleted_file_and_both_paths_of_a_rename_are_among_the_changed
    git("update-ref", "refs/remotes/origin/trunk", @base)
    git("mv", "README.md", "docs.md")
    commit("docs: move the readme\n\n#{FOOTER}\n")
    File.delete(File.join(@root, "sig", "old.rbs"))
    check = FastCheck.new(root: @root)

    assert_equal %w[README.md docs.md sig/old.rbs], check.changed
    assert_equal %w[docs.md], check.present
    assert_predicate check, :typed?
  end

  # A new file nobody has run git add on yet is one the check lints: the
  # pin prove test reached trunk with offenses RuboCop's autocorrect
  # mended in the gate, because the file was new.
  def test_a_new_file_git_does_not_track_yet_is_among_the_changed
    two_commits
    write("test/integration/new_test.rb" => "1\n", "tmp/ignored.rb" => "1\n", ".gitignore" => "tmp/\n")
    git("add", ".gitignore")

    assert_equal %w[.gitignore README.md gone.rb lib/new.rb test/integration/new_test.rb], FastCheck.new(root: @root).changed
  end

  # The shell scripts, workflows, and C the gate lints (LintFiles) that
  # a change touches are the ones the fast check lints. A comment in
  # bin/setup that shellcheck reads as a directive once reached trunk,
  # because the fast check ran no shellcheck.
  def test_the_changed_files_among_those_the_gate_lints_are_linted
    scripts = {
      "bin/setup" => "#!/usr/bin/env bash\n",
      "bin/check" => "#!/usr/bin/env ruby\n",
      ".github/scripts/pin.sh" => "#!/bin/sh\n",
      "bin/quiet" => "#!/bin/sh\n",
      ".github/workflows/ci.yml" => "on: push\n",
      ".github/workflows/fast.yml" => "on: push\n",
      "runtime/launcher/unix.c" => "int x;\n",
      "runtime/launcher/windows.c" => "int y;\n",
      "runtime/mobile/mobile.h" => "\n",
    }
    write(scripts.merge("Gemfile.lock" => "GEM\n"))
    git("update-ref", "refs/remotes/origin/trunk", commit("chore: add tools\n\n#{FOOTER}\n"))
    changed = scripts.except("bin/quiet", ".github/workflows/ci.yml", "runtime/launcher/windows.c")
    write(changed.transform_values { |text| "#{text}# shellcheck, and the rest.\n" }.merge("Gemfile.lock" => "GEM\n  specs:\n"))
    check = FastCheck.new(root: @root)

    assert_equal [%w[.github/scripts/pin.sh bin/setup], %w[.github/workflows/fast.yml], %w[runtime/launcher/unix.c runtime/mobile/mobile.h]],
      [check.among(LintFiles.shell(@root)), check.among(LintFiles.workflows(@root)), check.among(LintFiles.c(@root))]
    assert_predicate check, :restyled?
    refute_predicate check, :documented?
  end

  # 81da613d changed an integration test that failed on a Mac, 334b0cd4
  # removed a method that one called, and a line added to
  # .github/scripts/ruby-pin.sh failed another (#401, #422, #424), and the
  # check passed each unrun. So it runs the whole tier, unless every file
  # a change touches is one no integration test reads (FastCheck::UNREAD).
  def test_a_change_to_files_no_integration_test_reads_runs_none
    write("docs/contributors/design/tools.md" => "1\n", "AGENTS.md" => "1\n", "test/integration/one_test.rb" => "1\n")
    git("update-ref", "refs/remotes/origin/trunk", commit("docs: start\n\n#{FOOTER}\n"))
    write("docs/contributors/design/tools.md" => "2\n", "AGENTS.md" => "2\n", "docs/contributors/design/new.md" => "1\n")

    assert_empty FastCheck.new(root: @root).integration_tests
  end

  def test_a_change_to_nothing_runs_none
    write("test/integration/one_test.rb" => "1\n")
    git("update-ref", "refs/remotes/origin/trunk", commit("test: add a test\n\n#{FOOTER}\n"))

    assert_empty FastCheck.new(root: @root).integration_tests
  end

  def test_a_change_to_any_other_file_runs_every_integration_test
    write("test/integration/one_test.rb" => "1\n", "test/integration/two_test.rb" => "1\n", "test/unit_test.rb" => "1\n")
    git("update-ref", "refs/remotes/origin/trunk", commit("test: add tests\n\n#{FOOTER}\n"))
    changed = %w[
      lib/fledge.rb
      exe/fledge
      tasks/check.rake
      test/support/helper.rb
      test/test_helper.rb
      test/unit_test.rb
      test/integration/one_test.rb
      .github/scripts/mise-install.sh
      .github/workflows/ruby-spec.yml
      runtime/sources.yml
      docs/reference/fledge-kdl.md
      mise.toml
      examples/hello/main.rb
      notes.txt
    ]

    runs = changed.map do |path|
      kept = File.exist?(File.join(@root, path))
      write(path => "2\n")
      FastCheck.new(root: @root).integration_tests.tap { kept ? write(path => "1\n") : File.delete(File.join(@root, path)) }
    end

    assert_equal [%w[test/integration/one_test.rb test/integration/two_test.rb]] * changed.size, runs
  end

  def test_one_file_an_integration_test_reads_among_files_none_reads_runs_every_one
    write("test/integration/one_test.rb" => "1\n")
    git("update-ref", "refs/remotes/origin/trunk", commit("test: add a test\n\n#{FOOTER}\n"))
    write("docs/contributors/design/tools.md" => "1\n", "mise.toml" => "1\n")

    assert_equal %w[test/integration/one_test.rb], FastCheck.new(root: @root).integration_tests
  end

  def test_a_base_it_is_given_comes_before_origin_trunk
    first, second = two_commits

    assert_equal [second], FastCheck.new(root: @root, base: first).commits
  end

  # A checkout with no origin/trunk and no upstream gives no way to tell
  # which commits are about to be pushed; the last commit alone would
  # pass a push whose earlier commits no lint read.
  def test_with_no_base_known_it_stops_and_says_to_pass_one
    write("README.md" => "bye\n")
    commit("docs: say bye\n\n#{FOOTER}\n")
    check = FastCheck.new(root: @root)

    error = assert_raises(FastCheck::Error) { check.base }
    assert_includes error.message, "pass the base"
    assert_raises(FastCheck::Error) { check.commits }
    assert_raises(FastCheck::Error) { check.changed }
  end
end
