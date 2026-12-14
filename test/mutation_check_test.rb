# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/mutation"

# What a run is held to (tasks/mutation/check.rb): the files it covers
# have no more changes that no test runs, or that every test passes, than
# the record lists, and no fewer.
class MutationCheckTest < Minitest::Test
  SOURCE = "def rate(total)\n  (total >= 100) ? 10 : 0\nend\n"

  def mutant(status, line: 2, mutator: "EqualityOperator", replacement: "total > 100", reason: nil)
    {
"mutatorName" => mutator,
"replacement" => replacement,
"status" => status,
"statusReason" => reason,
"location" => { "start" => { "line" => line, "column" => 4 }, "end" => { "line" => line, "column" => 16 } },
}.compact
  end

  def report(by_file)
    files = by_file.transform_values { |mutants| { "source" => SOURCE, "mutants" => mutants } }
    Mutation::Report.parse(JSON.generate("files" => files))
  end

  def record(by_file) = Mutation::Record.new(by_file.transform_values { |uncovered, survived| Mutation::Counts.new(uncovered:, survived:) })

  def check(by_file, listed) = Mutation::Check.new(report: report(by_file), record: record(listed))

  def test_a_file_that_is_as_the_record_lists_it_passes
    found = check({ "lib/a.rb" => [mutant("Survived"), mutant("NoCoverage"), mutant("Killed")] }, "lib/a.rb" => [1, 1])

    assert_empty found.findings(%w[lib/a.rb])
  end

  def test_a_file_with_more_survivors_than_the_record_lists_fails_naming_each_change_and_its_line
    found = check({ "lib/a.rb" => [mutant("Survived"), mutant("Survived", replacement: "0")] }, "lib/a.rb" => [0, 1]).findings(%w[lib/a.rb])

    assert_equal 1, found.size
    assert_equal :worse, found.first.kind
    assert_equal <<~MESSAGE.chomp, found.first.to_s
      lib/a.rb has 2 changes that every test passes, and test/mutation_record.yml lists 1. Each is below; a test that fails for it, or a comment beside it that says why no test can (# Stryker disable next-line EqualityOperator: REASON) brings the count down:
        lib/a.rb:2:4 EqualityOperator: `total >= 100` becomes `total > 100`
        lib/a.rb:2:4 EqualityOperator: `total >= 100` becomes `0`
    MESSAGE
  end

  def test_a_file_with_more_changes_no_test_runs_than_the_record_lists_fails
    found = check({ "lib/a.rb" => [mutant("NoCoverage", mutator: "BlockStatement", replacement: "")] }, {}).findings(%w[lib/a.rb])

    assert_equal [:worse], found.map(&:kind)
    assert_equal <<~MESSAGE.chomp, found.first.to_s
      lib/a.rb has 1 change that no test runs, and test/mutation_record.yml lists 0. Each is below; a test that runs it brings the count down:
        lib/a.rb:2:4 BlockStatement: `total >= 100` becomes ``
    MESSAGE
  end

  def test_a_file_with_fewer_of_either_than_the_record_lists_fails_until_the_record_follows
    found = check({ "lib/a.rb" => [mutant("Survived")] }, "lib/a.rb" => [2, 3]).findings(%w[lib/a.rb])

    assert_equal [:behind], found.map(&:kind)
    assert_equal "lib/a.rb is better than test/mutation_record.yml lists it: 0 changes that no test runs (it lists 2) and 1 change that every test passes (it lists 3). " \
      "Run `bundle exec rake mutation:record` and commit test/mutation_record.yml with this change.", found.first.to_s
  end

  def test_only_what_is_better_is_named
    found = check({ "lib/a.rb" => [mutant("Survived"), mutant("NoCoverage")] }, "lib/a.rb" => [1, 3]).findings(%w[lib/a.rb])

    assert_equal "lib/a.rb is better than test/mutation_record.yml lists it: 1 change that every test passes (it lists 3). " \
      "Run `bundle exec rake mutation:record` and commit test/mutation_record.yml with this change.", found.first.to_s
  end

  def test_a_file_the_record_lists_and_the_report_lacks_is_at_zero
    found = check({}, "lib/a.rb" => [0, 1]).findings(%w[lib/a.rb])

    assert_equal [:behind], found.map(&:kind)
  end

  def test_one_count_better_and_the_other_worse_is_worse_only
    found = check({ "lib/a.rb" => [mutant("Survived"), mutant("Survived")] }, "lib/a.rb" => [3, 1]).findings(%w[lib/a.rb])

    assert_equal [:worse], found.map(&:kind)
  end

  def test_only_the_files_asked_for_are_judged
    found = check({ "lib/a.rb" => [mutant("Survived")], "lib/b.rb" => [mutant("Survived")] }, {})

    assert_equal %w[lib/b.rb], found.findings(%w[lib/b.rb]).map(&:file)
  end

  def test_a_comment_with_no_reason_fails_whatever_the_counts
    found = check({ "lib/a.rb" => [mutant("Ignored", reason: "Ignored using a comment")] }, {}).findings(%w[lib/a.rb])

    assert_equal [:unexplained], found.map(&:kind)
    assert_equal "lib/a.rb:2:4 turns off a change with no reason: write it after the mutator's name, as # Stryker disable next-line EqualityOperator: REASON", found.first.to_s
  end

  def test_a_run_that_ended_in_an_error_fails_and_asks_for_another
    found = check({ "lib/a.rb" => [mutant("RuntimeError", reason: "ended, and Ruby lost its status")] }, {}).findings(%w[lib/a.rb])

    assert_equal [:inconclusive], found.map(&:kind)
    assert_equal <<~MESSAGE.chomp, found.first.to_s
      lib/a.rb has 1 change whose run ended in an error that says nothing of the tests, so its counts can't be trusted. Run the check again; each is below:
        lib/a.rb:2:4 EqualityOperator: `total >= 100` becomes `total > 100`
    MESSAGE
  end

  def test_the_record_a_run_gives_has_the_runs_counts_for_its_files_and_nothing_for_a_dropped_one
    found = check({ "lib/a.rb" => [mutant("Survived")], "lib/b.rb" => [mutant("Killed")] }, "lib/a.rb" => [5, 5], "lib/b.rb" => [1, 1], "lib/c.rb" => [2, 0], "lib/gone.rb" => [1, 1])
    written = found.record(%w[lib/a.rb lib/b.rb], dropped: %w[lib/gone.rb])

    assert_equal({ "lib/a.rb" => Mutation::Counts.new(uncovered: 0, survived: 1), "lib/c.rb" => Mutation::Counts.new(uncovered: 2, survived: 0) }, written.to_h)
  end

  def test_the_record_is_never_written_worse_than_it_is
    found = check({ "lib/a.rb" => [mutant("Survived")] }, {})

    error = assert_raises(Mutation::Error) { found.record(%w[lib/a.rb], dropped: []) }
    assert_match(%r{\Alib/a\.rb has 1 change that every test passes}, error.message)
  end

  def test_the_record_is_written_when_the_only_findings_are_that_it_is_behind
    found = check({ "lib/a.rb" => [] }, "lib/a.rb" => [1, 0])

    assert_empty found.record(%w[lib/a.rb], dropped: []).files
  end

  def test_the_first_record_has_nothing_to_be_worse_than_but_still_refuses_a_file_it_cannot_count
    worse = check({ "lib/a.rb" => [mutant("Survived")] }, {})
    errored = check({ "lib/a.rb" => [mutant("RuntimeError")] }, {})

    assert_equal Mutation::Counts.new(uncovered: 0, survived: 1), worse.record(%w[lib/a.rb], dropped: [], first: true).counts("lib/a.rb")
    assert_raises(Mutation::Error) { errored.record(%w[lib/a.rb], dropped: [], first: true) }
  end
end
