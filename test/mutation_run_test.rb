# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/mutation_fakes"
require_relative "../tasks/mutation"

# One run of the check (tasks/mutation/run.rb), in a repository of the
# test's own, with a Stryker that answers a report the test gives it.
class MutationRunTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    %w[test/rate_test.rb test/other_test.rb].each do |path|
      FileUtils.mkdir_p(File.dirname(File.join(@dir, path)))
      File.write(File.join(@dir, path), "")
    end
    @out = StringIO.new
    @err = StringIO.new
  end

  def teardown = FileUtils.rm_rf(@dir)

  def record(text) = File.write(File.join(@dir, Mutation::Record::PATH), text)

  def recorded = File.read(File.join(@dir, Mutation::Record::PATH))

  def run_over(selection, json: MutationFakes.report({}), **)
    @stryker = MutationFakes::Stryker.new(json)
    Mutation::Run.new(root: @dir, stryker: @stryker, out: @out, err: @err).call(selection, out: File.join(@dir, "tmp", "report.json"), **)
  end

  def selection(*files, dropped: [], whole: false) = Mutation::Scope::Selection.new(files:, dropped:, whole:)

  def test_files_as_the_record_lists_them_pass_and_say_so
    record("lib/a.rb: {uncovered: 0, survived: 1}\n")

    status = run_over(selection("lib/a.rb"), json: MutationFakes.report("lib/a.rb" => [["Survived"], ["Killed"]]))

    assert_equal 0, status
    assert_equal "1 file of lib/ is as test/mutation_record.yml lists it.\n", @out.string
  end

  def test_stryker_is_asked_for_the_files_against_every_unit_test_with_the_concurrency_given
    record("")

    run_over(selection("lib/a.rb"), concurrency: 2)

    call = @stryker.calls.first

    assert_equal [%w[lib/a.rb], %w[test/other_test.rb test/rate_test.rb], 2], [call[:files], call[:tests], call[:concurrency]]
    assert_includes @err.string, "Trying the changes to 1 file of lib/ with Stryker (for Ruby) 9.9.9, against 2 unit test files: lib/a.rb"
  end

  def test_a_file_that_differs_fails_and_says_which_and_how_many
    record("")

    status = run_over(selection("lib/a.rb", "lib/b.rb"), json: MutationFakes.report("lib/a.rb" => [["Survived"]], "lib/b.rb" => [["Killed"]]))

    assert_equal 1, status
    assert_includes @err.string, "lib/a.rb has 1 change that every test passes, and test/mutation_record.yml lists 0."
    assert_includes @err.string, "\n1 of 2 files of lib/ differs from test/mutation_record.yml.\n"
    assert_empty @out.string
  end

  def test_no_file_to_try_runs_nothing_and_says_so
    assert_equal 0, run_over(selection)
    assert_empty @stryker.calls
    assert_equal "No file of lib/ changed, and none has a unit test that changed: there is nothing to try.\n", @out.string
  end

  def test_a_file_that_is_gone_but_for_the_record_is_checked_with_no_run
    record("lib/gone.rb: {uncovered: 1, survived: 0}\n")

    status = run_over(selection(dropped: %w[lib/gone.rb]))

    assert_equal 1, status
    assert_empty @stryker.calls
    assert_includes @err.string, "lib/gone.rb is better than test/mutation_record.yml lists it"
  end

  def test_a_check_with_no_record_says_how_to_make_one_before_it_tries_anything
    error = assert_raises(Mutation::Error) { run_over(selection("lib/a.rb")) }

    assert_match(%r{\Ano test/mutation_record\.yml: the first record comes from a run over all of lib/}, error.message)
    assert_empty @stryker.calls
  end

  def test_recording_writes_the_record_from_the_run_and_forgets_a_dropped_file
    record("lib/a.rb: {uncovered: 4, survived: 4}\nlib/gone.rb: {uncovered: 1, survived: 0}\nlib/untouched.rb: {uncovered: 2, survived: 0}\n")

    status = run_over(selection("lib/a.rb", dropped: %w[lib/gone.rb]), record: true, json: MutationFakes.report("lib/a.rb" => [["Survived"]]))

    assert_equal 0, status
    assert_equal "lib/a.rb: {uncovered: 0, survived: 1}\nlib/untouched.rb: {uncovered: 2, survived: 0}\n", recorded.lines.grep_v(/\A#/).join
    assert_equal "Wrote test/mutation_record.yml: 2 files of lib/ have changes that no test runs or that every test passes.\n", @out.string
  end

  def test_recording_starts_a_record_where_there_is_none_from_all_of_lib
    status = run_over(selection("lib/a.rb", whole: true), record: true, json: MutationFakes.report("lib/a.rb" => [["NoCoverage"]]))

    assert_equal 0, status
    assert_includes recorded, "lib/a.rb: {uncovered: 1, survived: 0}\n"
  end

  def test_the_first_record_from_a_part_of_lib_is_refused_since_the_files_it_leaves_out_would_be_held_to_zero
    status = run_over(selection("lib/a.rb"), record: true, json: MutationFakes.report("lib/a.rb" => [["NoCoverage"]]))

    assert_equal 1, status
    assert_includes @err.string, "test/mutation_record.yml doesn't exist, and a first record from part of lib/ would hold every other file to zero: record from all of lib/ (--all)"
    refute_path_exists File.join(@dir, Mutation::Record::PATH)
  end

  def test_recording_leaves_the_file_alone_when_the_run_finds_what_it_lists
    record("lib/a.rb: {uncovered: 0, survived: 1}\n")
    original = Mutation::Record.read(File.join(@dir, Mutation::Record::PATH)).to_s
    File.write(File.join(@dir, Mutation::Record::PATH), original)
    before = File.mtime(File.join(@dir, Mutation::Record::PATH))

    status = run_over(selection("lib/a.rb"), record: true, json: MutationFakes.report("lib/a.rb" => [["Survived"]]))

    assert_equal 0, status
    assert_equal before, File.mtime(File.join(@dir, Mutation::Record::PATH))
    assert_equal "test/mutation_record.yml is as this run finds it.\n", @out.string
  end

  def test_recording_never_makes_the_record_worse
    record("")

    status = run_over(selection("lib/a.rb"), record: true, json: MutationFakes.report("lib/a.rb" => [["Survived"]]))

    assert_equal 1, status
    assert_includes @err.string, "lib/a.rb has 1 change that every test passes"
    assert_equal "", recorded
  end

  def test_reports_of_earlier_runs_stand_in_for_a_run
    record("lib/a.rb: {uncovered: 0, survived: 1}\n")
    path = File.join(@dir, "earlier.json")
    File.write(path, MutationFakes.report("lib/a.rb" => [["Survived"]]))

    status = run_over(selection("lib/a.rb"), reports: [path])

    assert_equal 0, status
    assert_empty @stryker.calls
  end
end
