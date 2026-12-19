# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require_relative "../tasks/fast_check"
require_relative "../tasks/misses"

# The record of what lib/'s tests miss, and the check that holds each
# file to it (tasks/misses.rb), with pym's logs written by hand.
class MissesTest < Minitest::Test
  A = %w[NoControls BlockStatement x nil].freeze
  B = %w[FalselyAccepted EqualityOperator a\ >=\ b a\ >\ b].freeze
  C = %w[NoControls StringLiteral "hi" ""].freeze

  def entry(*misses, tests: [], static: [], unsure: []) = Misses::Entry.new(misses:, tests:, static:, unsure:)

  def record(entries) = Misses::Record.new(entries)

  def miss(path, fingerprint, line: 1)
    status, construct, code, change = fingerprint
    Pym::Miss.new(path:, line:, column: 3, status:, construct:, code: [code], change: [change])
  end

  def test_an_entry_counts_a_repeated_miss_as_often_as_it_occurs
    assert_equal [A], entry(A, A, B).beyond(entry(A, B))
    assert_empty entry(A, B).beyond(entry(B, A, C))
  end

  def test_an_entry_tells_the_misses_no_test_runs
    assert_equal [A, C], entry(A, B, C).uncontrolled
  end

  def test_the_record_reads_back_what_it_writes
    written = record("lib/b.rb" => entry(B, A, tests: %w[test/b_test.rb test/a_test.rb]), "lib/a.rb" => entry).dump
    read = Misses::Record.parse(written)

    assert_equal entry(A, B, tests: %w[test/a_test.rb test/b_test.rb]).to_h.transform_values(&:sort), read["lib/b.rb"].to_h.transform_values(&:sort)
    assert_equal entry, read["lib/a.rb"]
    assert written.start_with?(Misses::Record::HEADER)
    assert_operator written.index("lib/a.rb:"), :<, written.index("lib/b.rb:")
  end

  # One line for each miss, so that two changes to two misses merge.
  def test_the_record_holds_each_miss_on_a_line_of_its_own
    written = record("lib/a.rb" => entry(B, A, tests: %w[test/a_test.rb])).dump

    assert_includes written, "lib/a.rb:\n  misses:\n  - #{JSON.generate(B)}\n  - #{JSON.generate(A)}\n  tests:\n  - \"test/a_test.rb\"\n"
  end

  # The static misses are some of the misses, which the record lists a
  # second time, so that a check that runs no static change can tell
  # which of an entry's misses it can measure.
  def test_the_record_reads_back_which_misses_are_static
    written = record("lib/a.rb" => entry(A, B, static: [B]), "lib/b.rb" => entry(A)).dump
    read = Misses::Record.parse(written)

    assert_equal [B], read["lib/a.rb"].static
    assert_empty read["lib/b.rb"].static
    assert_includes written, "  static:\n  - #{JSON.generate(B)}\n"
    assert_equal 1, written.scan("  static:").size
  end

  # The changes whose tests end unsure even with longer time limits are
  # listed apart from the misses, by their changes alone.
  def test_the_record_reads_back_which_changes_end_unsure
    written = record("lib/a.rb" => entry(A, unsure: [B.drop(1)]), "lib/b.rb" => entry(A)).dump
    read = Misses::Record.parse(written)

    assert_equal [B.drop(1)], read["lib/a.rb"].unsure
    assert_empty read["lib/b.rb"].unsure
    assert_includes written, "  unsure:\n  - #{JSON.generate(B.drop(1))}\n"
    assert_equal 1, written.scan("  unsure:").size
  end

  def test_a_file_the_record_lacks_has_no_misses
    assert_equal Misses::Entry.none, Misses::Record.parse(nil)["lib/new.rb"]
    assert_equal Misses::Entry.none, Misses::Record.parse("# only words\n")["lib/new.rb"]
  end

  def test_the_record_tells_which_entries_changed
    base = record("lib/a.rb" => entry(A), "lib/b.rb" => entry(B), "lib/c.rb" => entry)
    head = record("lib/a.rb" => entry(A), "lib/b.rb" => entry, "lib/d.rb" => entry)

    assert_equal %w[lib/b.rb lib/c.rb lib/d.rb], head.changed_since(base).sort
  end

  def test_the_record_tells_which_files_a_test_file_reaches
    base = record("lib/a.rb" => entry(tests: %w[test/a_test.rb]), "lib/b.rb" => entry(tests: %w[test/b_test.rb test/a_test.rb]))

    assert_equal %w[lib/a.rb lib/b.rb], base.reached_by(%w[test/a_test.rb])
    assert_equal %w[lib/b.rb], base.reached_by(%w[test/b_test.rb])
  end

  def test_the_record_takes_what_was_measured_and_drops_the_files_gone
    base = record("lib/a.rb" => entry(A), "lib/b.rb" => entry(B))

    assert_equal({ "lib/a.rb" => entry, "lib/c.rb" => entry(C) }, base.with({ "lib/c.rb" => entry(C), "lib/a.rb" => entry }, gone: %w[lib/b.rb]).entries)
  end

  # A static change runs through every test, so it would tie each file to
  # every test file.
  def test_a_measurement_takes_each_files_misses_and_the_test_files_that_run_its_changes
    log = Pym::Log.new("[NoControls] BlockStatement\nlib/a.rb:2:3\n-   x\n+   nil\n\n")
    json = {
      "files" => { "lib/a.rb" => { "mutants" => [{ "coveredBy" => ["ATest#test_one"] }, { "coveredBy" => ["BTest#test_two"], "static" => true }] } },
      "testFiles" => { "test/a_test.rb" => { "tests" => [{ "id" => "ATest#test_one" }] }, "test/b_test.rb" => { "tests" => [{ "id" => "BTest#test_two" }] } },
    }

    entries = Misses::Measurement.new(log:, files: %w[lib/a.rb lib/b.rb], json:).entries

    assert_equal({ "lib/a.rb" => entry(A, tests: %w[test/a_test.rb]), "lib/b.rb" => entry }, entries)
  end

  def test_a_measurement_lists_the_misses_in_static_code_among_the_misses
    log = Pym::Log.new("[NoControls] BlockStatement\nlib/a.rb:2:3\n-   x\n+   nil\n\n[FalselyAccepted] EqualityOperator\nlib/a.rb:5:3\n-   a >= b\n+   a > b\nRan this red rabbit through every poka-yoke.\n\n")

    assert_equal entry(B, A, static: [B]), Misses::Measurement.new(log:, files: %w[lib/a.rb]).entries.fetch("lib/a.rb")
  end

  def selection(changed: [], base: record({}), head: base, present: %w[lib/a.rb lib/b.rb lib/c.rb], uncontrolled: nil)
    Misses::Selection.new(changed:, base:, head:, present:, uncontrolled:)
  end

  def test_a_change_to_a_file_of_lib_selects_it
    assert_equal %w[lib/b.rb], selection(changed: %w[lib/b.rb README.md lib/fledge/templates/x.erb]).files
  end

  def test_a_change_to_a_test_file_selects_the_files_it_reaches_in_the_base_record
    base = record("lib/a.rb" => entry(tests: %w[test/a_test.rb]), "lib/c.rb" => entry(tests: %w[test/c_test.rb]))

    assert_equal %w[lib/a.rb], selection(changed: %w[test/a_test.rb test/test_helper.rb], base:).files
  end

  # An entry changed by hand is measured, so the record never holds what
  # nobody measured.
  def test_a_change_to_a_files_entry_selects_it
    base = record("lib/a.rb" => entry(A))

    assert_equal %w[lib/a.rb], selection(base:, head: record("lib/a.rb" => entry)).files
  end

  # A change elsewhere can leave a file's code unrun by any test, which the
  # green rabbit test over all of lib/ shows, in either direction.
  def test_a_file_whose_changes_no_test_runs_differ_from_the_record_is_selected
    base = record("lib/a.rb" => entry(A, B), "lib/b.rb" => entry(C))

    files = selection(base:, uncontrolled: { "lib/a.rb" => [A], "lib/c.rb" => [C] }).files

    assert_equal %w[lib/b.rb lib/c.rb], files
  end

  # A check with time for only some files verifies the surest first: those
  # the change touches, then those whose entry it changes, then those whose
  # unrun code moved, then those a changed test file reaches.
  def test_the_files_come_surest_first_for_a_check_short_of_time
    base = record("lib/a.rb" => entry(tests: %w[test/a_test.rb]), "lib/b.rb" => entry(B), "lib/c.rb" => entry(C))
    head = record("lib/a.rb" => entry(tests: %w[test/a_test.rb]), "lib/b.rb" => entry, "lib/c.rb" => entry(C))
    present = %w[lib/a.rb lib/b.rb lib/c.rb lib/d.rb]

    chosen = selection(changed: %w[test/a_test.rb lib/d.rb], base:, head:, present:, uncontrolled: { "lib/c.rb" => [] })

    assert_equal %w[lib/d.rb lib/b.rb lib/c.rb lib/a.rb], chosen.prioritized
    assert_equal %w[lib/a.rb lib/b.rb lib/c.rb lib/d.rb], chosen.files
  end

  # The files the change touches, and those a test file it changes reaches
  # by the base's record, are known without the green rabbit test; the
  # files whose unrun code moved are not.
  def test_the_files_reached_without_the_green_rabbit_test_are_those_touched_and_those_a_changed_test_reaches
    base = record("lib/a.rb" => entry(tests: %w[test/a_test.rb]), "lib/b.rb" => entry(B), "lib/c.rb" => entry(C))
    head = record("lib/a.rb" => entry(tests: %w[test/a_test.rb]), "lib/b.rb" => entry, "lib/c.rb" => entry(C))
    present = %w[lib/a.rb lib/b.rb lib/c.rb lib/d.rb]

    chosen = selection(changed: %w[test/a_test.rb lib/d.rb], base:, head:, present:, uncontrolled: { "lib/c.rb" => [] })

    assert_equal %w[lib/d.rb lib/b.rb lib/a.rb], chosen.reached
  end

  # Runs at the same time share the processes of one run, the larger
  # shares first, and none goes without.
  def test_runs_at_the_same_time_share_the_processes_of_one
    assert_equal [6, 6, 6, 5], Misses.shares(4, processes: 23)
    assert_equal [23], Misses.shares(1, processes: 23)
    assert_equal [1, 1, 1], Misses.shares(3, processes: 3)
    assert_equal [1, 1], Misses.shares(2, processes: 1)
  end

  # The longest file goes first, so that the files a lane takes while a
  # long one runs are short; and each lane goes on until no path is left.
  def test_lanes_take_the_longest_file_first_and_go_on_until_none_is_left
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "lib"))
      lines = { "lib/a.rb" => 1, "lib/b.rb" => 3, "lib/c.rb" => 2, "lib/d.rb" => 3 }
      lines.each { |path, count| File.write(File.join(dir, path), "x\n" * count) }
      lanes = -> (at_once) { Misses::Lanes.new(root: dir, files: lines.keys, git: File.join(dir, ".git"), at_once:) }

      assert_equal %w[lib/b.rb lib/d.rb lib/c.rb lib/a.rb], lanes.call(1).run(lines.keys) { |path, **| path }
      assert_equal lines.keys, lanes.call(2).run(lines.keys) { |path, **| path }.sort
    end
  end

  # A copy is a work tree of its own over the checkout's repository, so
  # that tests which read the repository find it, and a copy left by a
  # run that was killed is emptied before the next one.
  def test_a_copy_holds_the_files_it_is_given_and_a_git_file_for_the_repository
    Dir.mktmpdir do |dir|
      git(dir, "init", "-q")
      FileUtils.mkdir_p(File.join(dir, "lib"))
      File.write(File.join(dir, "lib", "a.rb"), "x\n")
      into = File.join(dir, "tmp", "copy")
      FileUtils.mkdir_p(into)
      File.write(File.join(into, "left"), "")

      seen = Misses::Copy.within(dir, %w[lib/a.rb lib/gone.rb], git: File.join(dir, ".git"), into:) do |copy|
        [Dir.children(copy).sort, git(copy, "rev-parse", "--show-toplevel").strip, File.realpath(copy)]
      end

      assert_equal [%w[.git lib], seen[2]], seen.first(2)
      refute_path_exists into
    end
  end

  # A change that a file repeats is as many changes, each held against one.
  def test_items_are_counted_as_often_as_they_occur_when_one_list_is_held_against_another
    assert_equal %w[x], Misses.within(%w[x x y], %w[x])
    assert_equal %w[x y], Misses.without(%w[x x y], %w[x])
    assert_equal [A], entry(A, A, B).among([A.drop(1)])
  end

  # The guess: 45 seconds to set up, and a second and a half for each line.
  def test_a_file_fits_the_budget_by_its_lines
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "short.rb"), "x\n" * 36)
      File.write(File.join(dir, "long.rb"), "x\n" * 37)
      budget = Misses::Budget.new(seconds: 100, clock: -> { 0 })

      assert budget.fits?("short.rb", dir)
      refute budget.fits?("long.rb", dir)
    end
  end

  def test_a_file_gone_from_lib_is_not_verified_and_is_gone
    base = record("lib/gone.rb" => entry(A))

    assert_empty selection(changed: %w[lib/gone.rb], base:).files
    assert_equal %w[lib/gone.rb], selection(base:).gone
  end

  # A Controls in a folder that holds +tests+, for a change to +changed+.
  def controls(dir, changed:, base: record({}), tests: [])
    tests.each { |test| FileUtils.mkdir_p(File.dirname(File.join(dir, test))) && File.write(File.join(dir, test), "") }
    Misses::Controls.new(changed:, base:, root: dir)
  end

  # A test file the entry lists runs the file's code; one a changed file
  # of lib/ lists can be led into it; a changed unit test file can start
  # running it. A test file gone, and the other tiers', run nothing.
  def test_a_file_is_verified_with_the_test_files_that_can_run_its_code
    Dir.mktmpdir do |dir|
      base = record("lib/a.rb" => entry(tests: %w[test/a_test.rb test/gone_test.rb]), "lib/b.rb" => entry(tests: %w[test/b_test.rb]), "lib/c.rb" => entry(tests: %w[test/c_test.rb]))
      changed = %w[lib/b.rb test/new_test.rb test/integration/x_test.rb test/fixtures/app/test/y_test.rb test/misses.yml README.md]
      tests = %w[test/a_test.rb test/b_test.rb test/c_test.rb test/new_test.rb test/integration/x_test.rb test/fixtures/app/test/y_test.rb]

      assert_equal %w[test/a_test.rb test/b_test.rb test/new_test.rb], controls(dir, changed:, base:, tests:).of("lib/a.rb")
    end
  end

  # A helper, a fixture, or the bundle can change what any test does.
  def test_a_change_to_what_every_test_reads_verifies_with_every_unit_test
    Dir.mktmpdir do |dir|
      base = record("lib/a.rb" => entry(tests: %w[test/a_test.rb]))

      %w[test/test_helper.rb test/fixtures/app/Gemfile Gemfile.lock lib/fledge/templates/x.erb].each do |path|
        assert_equal Pym::TEST_FILES, controls(dir, changed: ["lib/a.rb", path], base:, tests: %w[test/a_test.rb]).of("lib/a.rb"), path
      end
    end
  end

  def test_a_file_no_test_file_can_be_told_for_verifies_with_every_unit_test
    Dir.mktmpdir do |dir|
      assert_equal Pym::TEST_FILES, controls(dir, changed: %w[lib/new.rb]).of("lib/new.rb")
    end
  end

  def judgment(measured, base:, head: base, misses: {}, gone: []) = Misses::Judgment.new(measured:, base:, head:, misses:, gone:)

  # The message names the file, and the line of each miss the record
  # lacks, not of those it has.
  def test_a_file_with_more_misses_than_the_base_allows_fails_naming_the_new_line
    base = record("lib/a.rb" => entry(A))
    misses = { "lib/a.rb" => [miss("lib/a.rb", A, line: 4), miss("lib/a.rb", B, line: 9)] }

    failures = judgment({ "lib/a.rb" => entry(A, B) }, base:, misses:).failures

    assert_equal ["lib/a.rb has 2 misses, where #{Misses::PATH} allows 1. Those it lacks:", "  lib/a.rb:9:3: [FalselyAccepted] EqualityOperator: a >= b => a > b"], failures
  end

  # Raising the record in the same push changes nothing: the base is what
  # the push is held to.
  def test_a_record_raised_with_the_change_still_fails
    base = record("lib/a.rb" => entry(A))
    head = record("lib/a.rb" => entry(A, B))

    refute_empty judgment({ "lib/a.rb" => entry(A, B) }, base:, head:).regressions
  end

  def test_a_new_file_with_a_miss_fails_since_it_is_tested_whole
    failure = judgment({ "lib/new.rb" => entry(C) }, base: record({})).failures.first

    assert_includes failure, "allows 0, since a file it lacks is tested whole"
  end

  # The record follows a file that improves, in the same push.
  def test_a_file_that_improved_fails_until_the_record_follows
    base = record("lib/a.rb" => entry(A, B))
    measured = { "lib/a.rb" => entry(A) }

    headline = "lib/a.rb: its entry in #{Misses::PATH} isn't what pym measured; run rake misses, and commit #{Misses::PATH}"

    assert_equal [headline, "  in the record, and not measured:", "    #{JSON.generate(B)}"], judgment(measured, base:).failures
    assert_empty judgment(measured, base:).regressions
    assert_empty judgment(measured, base:, head: record("lib/a.rb" => entry(A))).failures
  end

  # As many misses as before, though another one, is no worse.
  def test_a_file_that_traded_one_miss_for_another_is_no_worse
    base = record("lib/a.rb" => entry(A))

    assert_empty judgment({ "lib/a.rb" => entry(C) }, base:, head: record("lib/a.rb" => entry(C))).failures
  end

  # A measurement that differs on CI's computer can't be seen from another,
  # so the failure says what differs, in the misses and in the test files.
  def test_a_file_whose_entry_differs_says_how
    base = record("lib/a.rb" => entry(A, tests: %w[test/a_test.rb test/b_test.rb]))
    measured = { "lib/a.rb" => entry(C, tests: %w[test/a_test.rb test/c_test.rb]) }

    headline = "lib/a.rb: its entry in #{Misses::PATH} isn't what pym measured; run rake misses, and commit #{Misses::PATH}"
    lines = [
      headline,
      "  measured, and not in the record:",
      "    #{JSON.generate(C)}",
      "  in the record, and not measured:",
      "    #{JSON.generate(A)}",
      "  test files measured, and not in the record:",
      '    "test/c_test.rb"',
      "  test files in the record, and not measured:",
      '    "test/b_test.rb"',
]

    assert_equal lines, judgment(measured, base:).failures
  end

  # A run of rake misses leaves out static changes, so a record that
  # lags behind a static miss can only be brought up with a run that does.
  def test_a_file_whose_static_misses_differ_says_which_run_follows_them
    base = record("lib/a.rb" => entry(A, B, static: [B]))
    measured = { "lib/a.rb" => entry(A, C, static: [C]) }

    failures = judgment(measured, base:).failures

    assert_equal "  run rake \"misses[,static]\", which runs static changes, and commit #{Misses::PATH}", failures.last
    refute_includes judgment({ "lib/a.rb" => entry(A, C) }, base: record("lib/a.rb" => entry(A, B))).failures.join, "static"
  end

  # The list of test files chooses the tests that verify a file, and a file
  # that shows more misses under them is verified again with every unit
  # test, so a list that differs alone can't pass a miss.
  def test_a_file_whose_test_files_alone_differ_fails_nothing
    base = record("lib/a.rb" => entry(A, tests: %w[test/a_test.rb]))
    measured = { "lib/a.rb" => entry(A, tests: %w[test/b_test.rb]) }

    assert_empty judgment(measured, base:).failures
  end

  def test_what_got_no_worse_is_kept_for_the_record
    base = record("lib/a.rb" => entry(A), "lib/b.rb" => entry)

    assert_equal({ "lib/a.rb" => entry }, judgment({ "lib/a.rb" => entry, "lib/b.rb" => entry(B) }, base:).kept)
  end

  def test_a_file_gone_from_lib_that_the_record_still_lists_fails
    base = record("lib/gone.rb" => entry(A))

    assert_equal ["lib/gone.rb is gone from lib/, and #{Misses::PATH} still lists it; run rake misses, and commit #{Misses::PATH}"], judgment({}, base:, gone: %w[lib/gone.rb]).failures
    assert_empty judgment({}, base:, head: record({}), gone: %w[lib/gone.rb]).failures
  end

  # A pym that prints +green+ for a run that stops after the green rabbit
  # test, and otherwise prints +full+, or +narrow+ for a run of fewer than
  # every unit test, and writes +json+ where pym writes its JSON log, in
  # the folder it runs in. It keeps the test files each full run was given.
  FakePym = Struct.new(:green, :full, :json, :narrow) do
    def command(*arguments)
      calls << arguments
      text = arguments.include?("--green-rabbit-test-only") ? green : full_run(arguments)
      script = "require 'fileutils'; FileUtils.mkdir_p('reports/mutation'); File.write('reports/mutation/mutation.json', #{json.inspect}); print #{text.inspect}"
      [RbConfig.ruby, "-e", script]
    end

    def environment = {}

    def runs = @runs ||= []

    # The words after pym of each run, in order.
    def calls = @calls ||= []

    # Those that aren't a run that stops after the green rabbit test.
    def full_calls = calls.reject { |words| words.include?("--green-rabbit-test-only") }

    private def full_run(arguments)
      tests = arguments.each_cons(2).select { |flag, _| flag == "--minitest.test-files" }.map(&:last)
      runs << tests
      (tests == Pym::TEST_FILES || narrow.nil?) ? full : narrow
    end
  end

  def git(dir, *)
    out, status = Open3.capture2e("git", "-c", "user.name=t", "-c", "user.email=t@t", *, chdir: dir)
    assert_predicate status, :success?, out
    out
  end

  # A change to lib/a.rb: the green rabbit test finds lib/b.rb's change no
  # test runs as the record has it, so only lib/a.rb is verified in full,
  # and it lost its miss, which the check writes into the record.
  def test_the_check_verifies_what_the_change_can_have_made_worse_and_writes_the_record
    Dir.mktmpdir do |dir|
      git(dir, "init", "-q")
      FileUtils.mkdir_p([File.join(dir, "lib"), File.join(dir, "test")])
      File.write(File.join(dir, "lib", "a.rb"), "x\n")
      File.write(File.join(dir, "lib", "b.rb"), "y\n")
      File.write(File.join(dir, Misses::PATH), record("lib/a.rb" => entry(B), "lib/b.rb" => entry(A)).dump)
      git(dir, "add", "-A")
      git(dir, "commit", "-q", "-m", "base")
      File.write(File.join(dir, "lib", "a.rb"), "z\n")
      green = "[NoControls] BlockStatement\nlib/b.rb:1:1\n-   x\n+   nil\n\n"
      json = JSON.generate("files" => { "lib/a.rb" => { "mutants" => [{ "coveredBy" => ["ATest#test_a"] }] } }, "testFiles" => { "test/a_test.rb" => { "tests" => [{ "id" => "ATest#test_a" }] } })

      check = Misses::Check.new(root: dir, check: FastCheck.new(root: dir, base: "HEAD"), tool: FakePym.new(green, "", json))
      judgment, = check.judge_each(check.selection.files)

      assert_equal %w[lib/a.rb], check.selection.files
      assert_empty judgment.regressions
      assert check.write(judgment)
      assert_equal entry(tests: %w[test/a_test.rb]), Misses::Record.parse(File.read(File.join(dir, Misses::PATH)))["lib/a.rb"]
      refute check.write(judgment)
    end
  end

  # A repository whose record lists lib/a.rb with no misses, run by
  # test/a_test.rb, and whose working tree changes lib/a.rb.
  def changed_repository(dir)
    git(dir, "init", "-q")
    FileUtils.mkdir_p([File.join(dir, "lib"), File.join(dir, "test")])
    File.write(File.join(dir, "lib", "a.rb"), "x\n")
    File.write(File.join(dir, "test", "a_test.rb"), "")
    File.write(File.join(dir, Misses::PATH), record("lib/a.rb" => entry(tests: %w[test/a_test.rb])).dump)
    git(dir, "add", "-A")
    git(dir, "commit", "-q", "-m", "base")
    File.write(File.join(dir, "lib", "a.rb"), "y\n")
  end

  JSON_A = JSON.generate("files" => { "lib/a.rb" => { "mutants" => [{ "coveredBy" => ["ATest#test_a"] }] } }, "testFiles" => { "test/a_test.rb" => { "tests" => [{ "id" => "ATest#test_a" }] } })

  # A file no worse with the test files that run its code is no worse
  # with every test, which can only reject more.
  def test_a_file_no_worse_with_its_controls_is_verified_once
    Dir.mktmpdir do |dir|
      changed_repository(dir)
      pym = FakePym.new("", "", JSON_A, "")

      judgment, = Misses::Check.new(root: dir, check: FastCheck.new(root: dir, base: "HEAD"), tool: pym).judge_each(%w[lib/a.rb])

      assert_equal [%w[test/a_test.rb]], pym.runs
      assert_empty judgment.failures
    end
  end

  # A test file the record doesn't list for a file can still reject a
  # change in code that runs as the file loads, so a file worse with its
  # controls is verified again with every unit test, which decides.
  def test_a_file_worse_with_its_controls_is_verified_again_with_every_unit_test
    Dir.mktmpdir do |dir|
      changed_repository(dir)
      pym = FakePym.new("", "", JSON_A, "[FalselyAccepted] StringLiteral\nlib/a.rb:1:1\n-   \"hi\"\n+   \"\"\n\n")

      judgment, = Misses::Check.new(root: dir, check: FastCheck.new(root: dir, base: "HEAD"), tool: pym).judge_each(%w[lib/a.rb])

      assert_equal [%w[test/a_test.rb], Pym::TEST_FILES], pym.runs
      assert_empty judgment.failures
    end
  end

  # A repository whose record gives lib/a.rb +recorded+ (by default the
  # misses A and B, B in static code), and whose working tree changes
  # lib/a.rb.
  def repository_with_a_static_miss(dir, recorded = entry(A, B, static: [B]))
    git(dir, "init", "-q")
    FileUtils.mkdir_p([File.join(dir, "lib"), File.join(dir, "test")])
    File.write(File.join(dir, "lib", "a.rb"), "x\n")
    File.write(File.join(dir, Misses::PATH), record("lib/a.rb" => recorded).dump)
    git(dir, "add", "-A")
    git(dir, "commit", "-q", "-m", "base")
    File.write(File.join(dir, "lib", "a.rb"), "y\n")
  end

  LOG_A = "[NoControls] BlockStatement\nlib/a.rb:2:3\n-   x\n+   nil\n\n"
  LOG_C = "[NoControls] StringLiteral\nlib/a.rb:5:3\n-   \"hi\"\n+   \"\"\n\n"

  # pym's JSON log of a run that gave B's change in lib/a.rb +status+.
  def self.json_b(status)
    JSON.generate(
      "files" => {
        "lib/a.rb" => {
          "source" => "a >= b\n",
          "mutants" => [{ "mutatorName" => "EqualityOperator", "replacement" => ">", "location" => { "start" => { "line" => 1, "column" => 3 }, "end" => { "line" => 1, "column" => 5 } }, "status" => status, "static" => status == "Ignored" }],
        },
      },
    )
  end

  # pym's JSON log of a run that left out B's change, as it leaves out each
  # static change under --ignore-static.
  JSON_B_LEFT_OUT = json_b("Ignored")

  def check_of(dir, pym, without_static: false) = Misses::Check.new(root: dir, check: FastCheck.new(root: dir, base: "HEAD"), tool: pym, without_static:)

  # A run that leaves static changes out lists none of them, so the misses
  # of the base among the changes it left out stay as the base has them:
  # pym says nothing of them, and the file isn't read as improved.
  def test_a_check_without_static_changes_keeps_the_misses_of_the_changes_pym_left_out
    Dir.mktmpdir do |dir|
      repository_with_a_static_miss(dir)
      pym = FakePym.new("", LOG_A, JSON_B_LEFT_OUT)

      judgment, = check_of(dir, pym, without_static: true).judge_each(%w[lib/a.rb])

      assert_empty judgment.failures
      assert_equal entry(B, A, static: [B]), judgment.kept.fetch("lib/a.rb")
      assert_equal 1, pym.full_calls.size
      assert_includes pym.full_calls.first, "--ignore-static"
      refute_includes pym.full_calls.first, "--max-test-runner-reuse"
    end
  end

  # An entry can hold a static miss that its static list lacks. pym's JSON
  # log tells which changes it left out, so the miss stays, and the entry
  # lists it as static.
  def test_a_check_without_static_changes_keeps_a_miss_pym_left_out_that_the_entry_doesnt_list_as_static
    Dir.mktmpdir do |dir|
      repository_with_a_static_miss(dir, entry(A, B))

      judgment, = check_of(dir, FakePym.new("", LOG_A, JSON_B_LEFT_OUT), without_static: true).judge_each(%w[lib/a.rb])

      assert_empty judgment.failures
      assert_equal entry(B, A, static: [B]), judgment.kept.fetch("lib/a.rb")
    end
  end

  # A static change whose code a test also runs isn't left out: pym runs
  # it through the tests that run its code, so the run says what they do
  # with it, as with any other change, though the entry lists it as static.
  def test_a_check_without_static_changes_measures_a_static_change_pym_ran
    Dir.mktmpdir do |dir|
      repository_with_a_static_miss(dir)

      judgment, = check_of(dir, FakePym.new("", LOG_A, "{}"), without_static: true).judge_each(%w[lib/a.rb])

      assert_equal entry(A), judgment.kept.fetch("lib/a.rb")
    end
  end

  # A static change whose code a test also runs isn't left out: pym runs
  # it through the tests that run its code, so the run lists it, and the
  # record's static list must not add it a second time.
  def test_a_check_without_static_changes_counts_a_static_miss_that_the_run_lists_once
    Dir.mktmpdir do |dir|
      repository_with_a_static_miss(dir)
      log = "#{LOG_A}[FalselyAccepted] EqualityOperator\nlib/a.rb:4:3\n-   a >= b\n+   a > b\n\n"

      judgment, = check_of(dir, FakePym.new("", log, "{}"), without_static: true).judge_each(%w[lib/a.rb])

      assert_empty judgment.failures
      assert_equal [A, B].sort, judgment.kept.fetch("lib/a.rb").misses.sort
    end
  end

  # Without the option, the same log is an improvement, which the record
  # follows: a static miss that pym doesn't list is a miss it no longer
  # finds.
  def test_a_check_with_static_changes_runs_them
    Dir.mktmpdir do |dir|
      repository_with_a_static_miss(dir)
      pym = FakePym.new("", LOG_A, "{}")

      judgment, = check_of(dir, pym).judge_each(%w[lib/a.rb])

      refute_includes pym.calls.flatten, "--ignore-static"
      refute_empty judgment.failures
      assert_equal entry(A), judgment.kept.fetch("lib/a.rb")
    end
  end

  # A file with fewer misses than the record is no worse, with the test
  # files that run its code as with every unit test, so one verification
  # stands.
  def test_a_check_without_static_changes_verifies_once_a_file_that_finds_fewer_misses_than_the_record
    Dir.mktmpdir do |dir|
      repository_with_a_static_miss(dir)
      pym = FakePym.new("", "", JSON_B_LEFT_OUT)

      judgment, = check_of(dir, pym, without_static: true).judge_each(%w[lib/a.rb])

      assert_equal 1, pym.full_calls.size
      assert_equal entry(B, static: [B]), judgment.kept.fetch("lib/a.rb")
    end
  end

  LOG_B = "[FalselyAccepted] EqualityOperator\nlib/a.rb:1:3\n-   a >= b\n+   a > b\n\n"

  # A pym whose runs with longer time limits print +longer+ and write
  # +longer_json+, and whose other runs print +log+ and write +json+.
  PatientPym = Struct.new(:log, :json, :longer, :longer_json) do
    def command(*arguments)
      calls << arguments
      text, written = arguments.include?("--timeout-factor") ? [longer, longer_json] : [log, json]
      [RbConfig.ruby, "-e", "require 'fileutils'; FileUtils.mkdir_p('reports/mutation'); File.write('reports/mutation/mutation.json', #{written.inspect}); print #{text.inspect}"]
    end

    def environment = {}

    def calls = @calls ||= []
  end

  # A change past its time limit gets Timeout, which counts as detected,
  # and a busy computer slows a change past it as surely as a change that
  # never ends. So a miss of the base whose change got Timeout, or ended its
  # process early (RuntimeError), is verified again with longer limits, and
  # stays when that run finds it missed.
  def test_a_miss_whose_change_ran_past_its_time_limit_stays_when_a_run_with_longer_limits_finds_it_missed
    %w[Timeout RuntimeError].each do |status|
      Dir.mktmpdir do |dir|
        repository_with_a_static_miss(dir, entry(A, B))
        pym = PatientPym.new(LOG_A, MissesTest.json_b(status), LOG_A + LOG_B, MissesTest.json_b("Survived"))

        judgment, = check_of(dir, pym, without_static: true).judge_each(%w[lib/a.rb])

        assert_empty judgment.failures, status
        assert_equal entry(B, A), judgment.kept.fetch("lib/a.rb"), status
        longer = pym.calls.select { |words| words.include?("--timeout-factor") }
        assert_equal 1, longer.size, status
        assert_includes longer.first, "--ignore-static", status
      end
    end
  end

  # A change that never ends runs past any limit, and one the tests reject
  # is rejected however long it may run: either way the miss is gone.
  def test_a_miss_whose_change_a_run_with_longer_limits_detects_is_gone
    %w[Timeout Killed].each do |status|
      Dir.mktmpdir do |dir|
        repository_with_a_static_miss(dir, entry(A, B))
        pym = PatientPym.new(LOG_A, MissesTest.json_b("Timeout"), LOG_A, MissesTest.json_b(status))

        judgment, = check_of(dir, pym).judge_each(%w[lib/a.rb])

        assert_equal entry(A).misses, judgment.kept.fetch("lib/a.rb").misses, status
      end
    end
  end

  # misses.yml's daily run verifies a group of files in one run, which a
  # busy runner slows as it slows a run of one file.
  def test_the_daily_runs_verification_of_a_group_settles_a_miss_whose_change_ran_past_its_time_limit
    Dir.mktmpdir do |dir|
      repository_with_a_static_miss(dir, entry(A, B))
      pym = PatientPym.new(LOG_A, MissesTest.json_b("Timeout"), LOG_A + LOG_B, MissesTest.json_b("Survived"))

      judgment = check_of(dir, pym).judge(%w[lib/a.rb], gone: [])

      assert_empty judgment.failures
      assert_equal 1, pym.calls.count { |words| words.include?("--timeout-factor") }
    end
  end

  # A change that a push adds, which no record lists, can be a miss that a
  # busy computer ends with Timeout, so it is verified again with longer
  # limits, and a miss there fails the push, with its line, as it does on
  # a computer fast enough to finish it the first time.
  def test_a_change_the_base_doesnt_list_that_ran_past_its_time_limit_is_a_miss_when_a_run_with_longer_limits_finds_it_missed
    Dir.mktmpdir do |dir|
      repository_with_a_static_miss(dir, entry(A))
      pym = PatientPym.new(LOG_A, MissesTest.json_b("Timeout"), LOG_A + LOG_B, MissesTest.json_b("Survived"))

      judgment, = check_of(dir, pym, without_static: true).judge_each(%w[lib/a.rb])

      assert_equal ["lib/a.rb has 2 misses, where #{Misses::PATH} allows 1. Those it lacks:", "  lib/a.rb:1:3: [FalselyAccepted] EqualityOperator: a >= b => a > b"], judgment.regressions
      assert_equal 1, pym.calls.count { |words| words.include?("--timeout-factor") }
    end
  end

  # A change that ends unsure even with longer limits, such as one that
  # never ends, is listed as unsure, so that the next check knows it.
  def test_a_change_unsure_with_longer_limits_too_is_listed_as_unsure
    Dir.mktmpdir do |dir|
      repository_with_a_static_miss(dir, entry(A))
      pym = PatientPym.new(LOG_A, MissesTest.json_b("Timeout"), LOG_A, MissesTest.json_b("Timeout"))

      judgment, = check_of(dir, pym).judge_each(%w[lib/a.rb])

      assert_empty judgment.failures
      assert_equal entry(A, unsure: [B.drop(1)]), judgment.kept.fetch("lib/a.rb")
      assert_equal 1, pym.calls.count { |words| words.include?("--timeout-factor") }
    end
  end

  # A run with longer limits settles the changes that were in doubt, and
  # leaves the other changes that its first run ended unsure as they were.
  def test_an_entry_settled_keeps_the_unsure_changes_that_were_not_in_doubt
    in_doubt = B.drop(1)
    kept = C.drop(1)

    settled = entry(A, unsure: [in_doubt, kept]).with_settled([in_doubt], entry(B, unsure: []))

    assert_equal entry(B, A, unsure: [kept]), settled
  end

  def test_an_entry_settled_takes_from_the_longer_run_only_the_unsure_changes_that_were_in_doubt
    in_doubt = B.drop(1)

    settled = entry(A, unsure: [in_doubt]).with_settled([in_doubt], entry(unsure: [in_doubt, C.drop(1)]))

    assert_equal entry(A, unsure: [in_doubt]), settled
  end

  # The run that settles a file's changes lists a miss the first run
  # listed too, and the failure gives each miss once.
  def test_a_miss_that_a_run_and_the_run_settling_it_both_list_is_one_line_of_the_failure
    Dir.mktmpdir do |dir|
      repository_with_a_static_miss(dir, entry)
      pym = PatientPym.new(LOG_A, MissesTest.json_b("Timeout"), LOG_A + LOG_B, MissesTest.json_b("Survived"))

      judgment, = check_of(dir, pym).judge_each(%w[lib/a.rb])

      headline = "lib/a.rb has 2 misses, where #{Misses::PATH} allows 0, since a file it lacks is tested whole. Those it lacks:"
      assert_equal [headline, "  lib/a.rb:2:3: [NoControls] BlockStatement: x => nil", "  lib/a.rb:1:3: [FalselyAccepted] EqualityOperator: a >= b => a > b"], judgment.regressions
    end
  end

  # The run that settles a file's changes ends at the check's deadline
  # too, and the file is one the check had no time for.
  def test_a_run_with_longer_limits_that_passes_the_budgets_deadline_is_stopped_and_its_file_skipped
    Dir.mktmpdir do |dir|
      repository_with_a_static_miss(dir, entry(A))
      late = false
      first = "require 'fileutils'; FileUtils.mkdir_p('reports/mutation'); File.write('reports/mutation/mutation.json', #{MissesTest.json_b('Timeout').inspect}); print #{LOG_A.inspect}"
      pym = Object.new
      pym.define_singleton_method(:environment) { {} }
      pym.define_singleton_method(:command) do |*arguments|
        longer = arguments.include?("--timeout-factor")
        late ||= longer
        [RbConfig.ruby, "-e", longer ? "sleep 60" : first]
      end
      budget = Misses::Budget.new(seconds: 100, clock: -> { late ? 1000 : 0 })
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      judgment, skipped = check_of(dir, pym).judge_each(%w[lib/a.rb], budget:)

      assert_equal %w[lib/a.rb], skipped
      assert_empty judgment.kept
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 30
    end
  end

  # A pym that answers each run by +answers+, keyed by whether the run
  # takes every unit test and whether it has longer time limits, with the
  # clear-text log and the JSON log it writes.
  ChoosyPym = Struct.new(:answers) do
    def command(*arguments)
      calls << arguments
      tests = arguments.each_cons(2).select { |flag, _| flag == "--minitest.test-files" }.map(&:last)
      text, written = answers.fetch([tests == Pym::TEST_FILES, arguments.include?("--timeout-factor")])
      [RbConfig.ruby, "-e", "require 'fileutils'; FileUtils.mkdir_p('reports/mutation'); File.write('reports/mutation/mutation.json', #{written.inspect}); print #{text.inspect}"]
    end

    def environment = {}

    def calls = @calls ||= []
  end

  # A busy computer can end a change of a file with Timeout in its run
  # with its controls, which then shows no more misses than the base. The
  # run with longer limits can find it missed there, and the file is
  # verified again with every unit test, as on a computer that finished
  # the change the first time.
  def test_a_file_worse_with_its_controls_once_settled_is_verified_again_with_every_unit_test
    Dir.mktmpdir do |dir|
      changed_repository(dir)
      pym = ChoosyPym.new({
        [false, false] => ["", MissesTest.json_b("Timeout")],
        [false, true] => [LOG_B, MissesTest.json_b("Survived")],
        [true, false] => ["", MissesTest.json_b("Killed")],
      })

      judgment, = check_of(dir, pym).judge_each(%w[lib/a.rb])

      assert_empty judgment.failures
      assert_equal entry(tests: []), judgment.kept.fetch("lib/a.rb").with(tests: [])
    end
  end

  # A change the base lists as unsure ended so with longer limits, so a
  # run that ends it so again is verified once.
  def test_a_change_the_base_lists_as_unsure_that_ran_past_its_time_limit_is_verified_once
    Dir.mktmpdir do |dir|
      repository_with_a_static_miss(dir, entry(A, unsure: [B.drop(1)]))
      pym = PatientPym.new(LOG_A, MissesTest.json_b("Timeout"), "", "{}")

      judgment, = check_of(dir, pym).judge_each(%w[lib/a.rb])

      assert_equal entry(A, unsure: [B.drop(1)]), judgment.kept.fetch("lib/a.rb")
      refute(pym.calls.any? { |words| words.include?("--timeout-factor") })
    end
  end

  # A change the base lists as unsure that a run finishes is no longer
  # unsure, and the entry follows.
  def test_a_change_the_base_lists_as_unsure_that_a_run_finishes_leaves_the_list
    Dir.mktmpdir do |dir|
      repository_with_a_static_miss(dir, entry(A, unsure: [B.drop(1)]))

      judgment, = check_of(dir, PatientPym.new(LOG_A, MissesTest.json_b("Killed"), "", "{}")).judge_each(%w[lib/a.rb])

      assert_equal entry(A), judgment.kept.fetch("lib/a.rb")
    end
  end

  # A check without static changes says nothing of the static changes it
  # leaves out, so those the base lists as unsure stay listed.
  def test_a_check_without_static_changes_keeps_the_unsure_changes_pym_left_out
    Dir.mktmpdir do |dir|
      repository_with_a_static_miss(dir, entry(A, unsure: [B.drop(1)]))

      judgment, = check_of(dir, FakePym.new("", LOG_A, JSON_B_LEFT_OUT), without_static: true).judge_each(%w[lib/a.rb])

      assert_equal entry(A, unsure: [B.drop(1)]), judgment.kept.fetch("lib/a.rb")
    end
  end

  # A file worse with its controls is measured again with every unit test,
  # and neither run gives pym the static changes.
  def test_a_check_without_static_changes_verifies_again_with_every_unit_test_a_file_worse_with_its_controls
    Dir.mktmpdir do |dir|
      changed_repository(dir)
      pym = FakePym.new("", "", JSON_A, LOG_C)

      judgment, = check_of(dir, pym, without_static: true).judge_each(%w[lib/a.rb])

      assert_equal [%w[test/a_test.rb], Pym::TEST_FILES], pym.runs
      assert(pym.full_calls.all? { |words| words.include?("--ignore-static") })
      assert_empty judgment.failures
    end
  end

  # A check without static changes that finds a miss the base lacks fails the file as any
  # run does, counting the static misses the base lists.
  def test_a_check_without_static_changes_fails_a_file_with_a_new_miss
    Dir.mktmpdir do |dir|
      repository_with_a_static_miss(dir)

      judgment, = check_of(dir, FakePym.new("", LOG_A + LOG_C, JSON_B_LEFT_OUT), without_static: true).judge_each(%w[lib/a.rb])

      assert_equal ["lib/a.rb has 3 misses, where #{Misses::PATH} allows 2. Those it lacks:"], judgment.regressions.first(1)
    end
  end

  # The green rabbit test runs no change, so it has nothing to leave out.
  def test_a_check_without_static_changes_runs_the_green_rabbit_test_as_any_other
    Dir.mktmpdir do |dir|
      repository_with_a_static_miss(dir)
      pym = FakePym.new("", "", "{}")

      check_of(dir, pym, without_static: true).selection

      refute_includes pym.calls.flatten, "--ignore-static"
    end
  end

  # A pym whose green rabbit test waits for +marker+, for at most ten
  # seconds, and then prints +green+.
  WaitingPym = Struct.new(:marker, :green) do
    def command(*) = [RbConfig.ruby, "-e", "20.times { break if File.exist?(#{marker.inspect}); sleep 0.5 }; print #{green.inspect}"]
    def environment = {}
  end

  # The files the change touches go first, and verifying them needn't
  # wait for the green rabbit test over all of lib/, which runs beside
  # them; the files whose unrun code moved come once it has ended.
  def test_the_touched_files_come_while_the_green_rabbit_test_runs
    Dir.mktmpdir do |dir|
      changed_repository(dir)
      File.write(File.join(dir, "lib", "b.rb"), "z\n")
      git(dir, "add", "lib/b.rb")
      git(dir, "commit", "-q", "-m", "b")
      marker = File.join(dir, "verifying")
      green = "[NoControls] BlockStatement\nlib/b.rb:1:1\n-   z\n+   nil\n\n"
      check = Misses::Check.new(root: dir, check: FastCheck.new(root: dir, base: "HEAD"), tool: WaitingPym.new(marker, green))
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      chosen = check.chosen.map do |file|
        File.write(marker, "")
        [file, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started]
      end

      assert_equal %w[lib/a.rb lib/b.rb], chosen.map(&:first)
      assert_operator chosen.first.last, :<, 5
    end
  end

  # A check that stops, as when a verification fails, leaves no green
  # rabbit test running.
  def test_a_check_that_stops_ends_the_green_rabbit_test
    Dir.mktmpdir do |dir|
      changed_repository(dir)
      pid = File.join(dir, "pid")
      pym = Struct.new(:pid) do
        def command(*) = [RbConfig.ruby, "-e", "File.write(#{pid.inspect}, Process.pid.to_s); sleep 60"]
        def environment = {}
      end
      check = Misses::Check.new(root: dir, check: FastCheck.new(root: dir, base: "HEAD"), tool: pym.new(pid))

      assert_raises(Interrupt) do
        check.chosen.each do
          sleep 0.05 until File.size?(pid)
          raise Interrupt
        end
      end

      assert_raises(Errno::ESRCH) { Process.kill(0, Integer(File.read(pid))) }
    end
  end

  # The files a changed test file reaches go first with those the change
  # touches, beside the green rabbit test, which only the files whose
  # unrun code moved wait for.
  def test_the_files_a_changed_test_reaches_come_while_the_green_rabbit_test_runs
    Dir.mktmpdir do |dir|
      changed_repository(dir)
      git(dir, "checkout", "-q", "--", "lib/a.rb")
      File.write(File.join(dir, "lib", "b.rb"), "z\n")
      git(dir, "add", "lib/b.rb")
      git(dir, "commit", "-q", "-m", "b")
      File.write(File.join(dir, "test", "a_test.rb"), "# changed\n")
      marker = File.join(dir, "verifying")
      green = "[NoControls] BlockStatement\nlib/b.rb:1:1\n-   z\n+   nil\n\n"
      check = Misses::Check.new(root: dir, check: FastCheck.new(root: dir, base: "HEAD"), tool: WaitingPym.new(marker, green))
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      sets = check.phases.map do |files|
        File.write(marker, "")
        [files, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started]
      end

      assert_equal [%w[lib/a.rb], %w[lib/b.rb]], sets.map(&:first)
      assert_operator sets.first.last, :<, 5
    end
  end

  # A pym that notes in +notes+ (a folder) where it runs, what it was
  # asked, and what it finds there, and waits until +meeting+ runs have
  # noted, which runs one after another never do, before it writes +json+
  # and prints +log+. A file named fail in +notes+ makes the run of
  # lib/a.rb fail.
  MeetingPym = Struct.new(:notes, :meeting, :log, :json) do
    def command(*arguments)
      script = <<~RUBY
        require "fileutils"; require "json"
        File.write(File.join(#{notes.inspect}, "\#{Process.pid}.json"), JSON.generate(cwd: Dir.pwd, arguments: ARGV, a: File.read("lib/a.rb"), git: system("git", "rev-parse", "--verify", "-q", "HEAD", out: File::NULL), bundle: File.exist?(".bundle/config"), removed: File.exist?("lib/removed.rb")))
        exit 2 if File.exist?(File.join(#{notes.inspect}, "fail")) && ARGV.last == "lib/a.rb"
        100.times { break if Dir.children(#{notes.inspect}).count { |name| name.end_with?(".json") } >= #{meeting}; sleep 0.1 }
        FileUtils.mkdir_p("reports/mutation")
        File.write("reports/mutation/mutation.json", #{json.inspect})
        print #{log.inspect}
      RUBY
      [RbConfig.ruby, "-e", script, *arguments]
    end

    def environment = {}

    # What each run noted, in no order.
    def runs = Dir.children(notes).grep(/\.json\z/).map { |name| JSON.parse(File.read(File.join(notes, name))) }
  end

  # A repository whose record lists lib/a.rb and lib/b.rb, and whose working
  # tree changes both and removes a tracked file, with a .bundle folder
  # that git ignores.
  def two_changed_files(dir)
    git(dir, "init", "-q")
    FileUtils.mkdir_p([File.join(dir, "lib"), File.join(dir, "test"), File.join(dir, ".bundle")])
    File.write(File.join(dir, ".gitignore"), "/.bundle/\n/tmp/\n")
    File.write(File.join(dir, ".bundle", "config"), "---\n")
    %w[a b removed].each { |name| File.write(File.join(dir, "lib", "#{name}.rb"), "x\n") }
    File.write(File.join(dir, Misses::PATH), record("lib/a.rb" => entry, "lib/b.rb" => entry).dump)
    git(dir, "add", "-A")
    git(dir, "commit", "-q", "-m", "base")
    %w[a b].each { |name| File.write(File.join(dir, "lib", "#{name}.rb"), "y\n") }
    FileUtils.rm(File.join(dir, "lib", "removed.rb"))
  end

  def meeting_pym(dir, meeting, log: "")
    notes = File.join(dir, "notes")
    FileUtils.mkdir_p(notes)
    MeetingPym.new(notes, meeting, log, "{}")
  end

  # pym writes its JSON log under reports/ in the folder it starts in, and
  # runs the tests there, so each run beside another starts in a copy of
  # the checkout as the working tree has it, and takes its share of the
  # processes one run would have.
  def test_files_verified_at_the_same_time_each_start_pym_in_a_copy_of_the_checkout_with_a_share_of_the_processes
    Dir.mktmpdir do |dir|
      two_changed_files(dir)
      pym = meeting_pym(dir, 2)

      judgment = check_of(dir, pym).judge_together([%w[lib/a.rb lib/b.rb]])

      runs = pym.runs.reject { |run| run["arguments"].include?("--green-rabbit-test-only") }
      assert_equal %w[lib/a.rb lib/b.rb], runs.map { |run| run["arguments"].last }.sort
      assert_equal 2, runs.map { |run| run["cwd"] }.uniq.size
      assert(runs.all? { |run| run["cwd"].start_with?(File.join(File.realpath(dir), "tmp", "misses", "copy-")) })
      assert(runs.all? { |run| run["a"] == "y\n" && run["git"] && run["bundle"] && !run["removed"] })
      assert_equal Misses.shares(2).sort, runs.map { |run| Integer(run["arguments"][run["arguments"].index("--concurrency") + 1]) }.sort
      assert_empty Dir.glob(File.join(dir, "tmp", "misses", "copy-*"))
      assert_equal %w[lib/a.rb lib/b.rb], judgment.kept.keys.sort
    end
  end

  # Whether a file ran beside another changes nothing that is judged.
  def test_files_verified_at_the_same_time_are_judged_as_one_after_another
    Dir.mktmpdir do |dir|
      two_changed_files(dir)
      together = check_of(dir, meeting_pym(dir, 1, log: LOG_A)).judge_together([%w[lib/a.rb], [], %w[lib/b.rb]])
      one_by_one, = check_of(dir, FakePym.new("", LOG_A, "{}")).judge_each(%w[lib/a.rb lib/b.rb])

      assert_equal one_by_one.kept, together.kept
      assert_equal one_by_one.failures, together.failures
    end
  end

  # A verification that fails ends those beside it, and no copy is left.
  def test_a_failed_verification_ends_the_ones_beside_it_and_leaves_no_copy
    Dir.mktmpdir do |dir|
      two_changed_files(dir)
      pym = meeting_pym(dir, 99)
      File.write(File.join(pym.notes, "fail"), "")
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      assert_raises(Pym::Error) { check_of(dir, pym).judge_together([%w[lib/b.rb lib/a.rb]]) }

      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 8
      assert_empty Dir.glob(File.join(dir, "tmp", "misses", "copy-*"))
      Dir.children(pym.notes).grep(/\A\d+\.json\z/).each do |name|
        assert_raises(Errno::ESRCH) { Process.kill(0, Integer(name.delete_suffix(".json"))) }
      end
    end
  end

  # A file whose guessed time is past what is left is skipped, and a
  # shorter one after it still verified; the step never fails for time.
  def test_a_check_short_of_time_skips_what_doesnt_fit_and_verifies_the_rest
    Dir.mktmpdir do |dir|
      git(dir, "init", "-q")
      FileUtils.mkdir_p([File.join(dir, "lib"), File.join(dir, "test")])
      File.write(File.join(dir, "lib", "long.rb"), "x\n" * 200)
      File.write(File.join(dir, "lib", "short.rb"), "x\n")
      File.write(File.join(dir, Misses::PATH), record({}).dump)
      git(dir, "add", "-A")
      git(dir, "commit", "-q", "-m", "base")
      check = Misses::Check.new(root: dir, check: FastCheck.new(root: dir, base: "HEAD"), tool: FakePym.new("", "", JSON.generate("files" => {})))

      judgment, skipped = check.judge_each(%w[lib/long.rb lib/short.rb], budget: Misses::Budget.new(seconds: 100, clock: -> { 0 }))

      assert_equal %w[lib/long.rb], skipped
      assert_equal({ "lib/short.rb" => entry }, judgment.kept)
      assert_empty judgment.failures
    end
  end

  # The push that adds the record compares with a commit that lacks it.
  def test_a_base_from_before_the_record_takes_the_record_the_change_brings
    Dir.mktmpdir do |dir|
      git(dir, "init", "-q")
      git(dir, "commit", "-q", "--allow-empty", "-m", "base")
      FileUtils.mkdir_p(File.join(dir, "test"))
      File.write(File.join(dir, Misses::PATH), record("lib/a.rb" => entry(A)).dump)

      check = Misses::Check.new(root: dir, check: FastCheck.new(root: dir, base: "HEAD"), tool: nil)

      assert_equal entry(A), check.base["lib/a.rb"]
    end
  end

  # A push that touches only what pym never reads, such as the docs, leaves
  # the check with nothing to run pym for.
  def test_the_check_has_something_to_measure_only_after_a_change_pym_reads
    Dir.mktmpdir do |dir|
      git(dir, "init", "-q")
      git(dir, "commit", "-q", "--allow-empty", "-m", "base")
      FileUtils.mkdir_p([File.join(dir, "docs"), File.join(dir, "lib")])
      File.write(File.join(dir, "docs", "guide.md"), "words\n")
      check = -> { Misses::Check.new(root: dir, check: FastCheck.new(root: dir, base: "HEAD"), tool: nil) }

      refute_predicate check.call, :measured?
      File.write(File.join(dir, "lib", "a.rb"), "x\n")

      assert_predicate check.call, :measured?
    end
  end

  # pym writes its logs under reports/, and reuse lint reads the working
  # copy but what git ignores, so a gate run after rake misses would
  # fail on them.
  def test_git_ignores_the_logs_pym_writes
    root = File.expand_path("..", __dir__)

    %w[reports/mutation/mutation.json reports/mutation/mutation.html reports/pym-incremental.json].each do |path|
      _out, status = Open3.capture2e("git", "check-ignore", "-q", "--no-index", path, chdir: root)

      assert_predicate status, :success?, "git doesn't ignore #{path}"
    end
  end

  def test_files_are_grouped_by_their_lines_the_longest_first
    Dir.mktmpdir do |dir|
      { "a" => 500, "b" => 300, "c" => 200, "d" => 700 }.each { |name, lines| File.write(File.join(dir, name), "x\n" * lines) }

      assert_equal [%w[d], %w[a], %w[b c]], Misses.shards(%w[a b c d], dir, lines: 600)
    end
  end
end
