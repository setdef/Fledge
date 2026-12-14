# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/mutation"

# What Stryker (for Ruby)'s JSON report says of each file's mutants
# (tasks/mutation/report.rb), from reports the test writes.
class MutationReportTest < Minitest::Test
  SOURCE = "def rate(total)\n  (total >= 100) ? 10 : 0\nend\n"

  def mutant(status, line: 2, column: 4, end_column: 16, mutator: "EqualityOperator", replacement: "total > 100", reason: nil)
    {
"id" => "1",
"mutatorName" => mutator,
"replacement" => replacement,
"status" => status,
"location" => { "start" => { "line" => line, "column" => column }, "end" => { "line" => line, "column" => end_column } },
"statusReason" => reason,
}.compact
  end

  def report(*mutants, path: "lib/rate.rb", source: SOURCE)
    document = { "schemaVersion" => "1.0", "files" => { path => { "language" => "ruby", "source" => source, "mutants" => mutants } } }
    Mutation::Report.parse(JSON.generate(document))
  end

  def test_a_file_counts_the_changes_no_test_runs_and_the_ones_every_test_passes
    found = report(mutant("NoCoverage"), mutant("Survived"), mutant("Survived"), mutant("Killed"), mutant("Timeout"), mutant("CompileError"))

    assert_equal %w[lib/rate.rb], found.files
    assert_equal Mutation::Counts.new(uncovered: 1, survived: 2), found.counts("lib/rate.rb")
  end

  def test_a_file_with_no_mutant_that_counts_is_at_zero
    assert_equal Mutation::Counts.new(uncovered: 0, survived: 0), report(mutant("Killed")).counts("lib/rate.rb")
  end

  def test_a_change_with_a_reason_beside_the_code_counts_for_nothing
    found = report(mutant("Ignored", reason: "at 100 both branches give the same fee"))

    assert_equal Mutation::Counts.new(uncovered: 0, survived: 0), found.counts("lib/rate.rb")
    assert_empty found.unexplained("lib/rate.rb")
  end

  def test_a_comment_with_no_reason_is_unexplained
    found = report(mutant("Ignored", reason: "Ignored using a comment"), mutant("Ignored", reason: "its file loaded before Stryker (for Ruby) could put its mutants in it"))

    assert_equal [2], found.unexplained("lib/rate.rb").map(&:line)
  end

  def test_a_change_whose_run_ended_in_an_error_is_inconclusive
    found = report(mutant("RuntimeError", reason: "ended, and Ruby lost its status"), mutant("Killed"))

    assert_equal 1, found.inconclusive("lib/rate.rb").size
    assert_equal Mutation::Counts.new(uncovered: 0, survived: 0), found.counts("lib/rate.rb")
  end

  def test_a_change_says_where_it_is_what_it_replaces_and_what_replaces_it
    survivor = report(mutant("Survived")).survivors("lib/rate.rb").first

    assert_equal ["lib/rate.rb", 2, 4, "EqualityOperator", "total >= 100", "total > 100", :survived],
      [survivor.file, survivor.line, survivor.column, survivor.mutator, survivor.original, survivor.replacement, survivor.status]
  end

  def test_the_uncovered_changes_are_listed_apart_from_the_survivors
    found = report(mutant("NoCoverage", line: 1, column: 5, end_column: 15, replacement: "", mutator: "BlockStatement"), mutant("Survived"))

    assert_equal [1], found.uncovered("lib/rate.rb").map(&:line)
    assert_equal [2], found.survivors("lib/rate.rb").map(&:line)
  end

  # Columns count UTF-16 code units, as JavaScript counts a string's
  # index, so a character outside the basic plane takes two.
  def test_columns_count_utf_16_code_units
    source = "x = \"😀\" + 1\n"
    found = report(mutant("Survived", line: 1, column: 10, end_column: 13, replacement: "1 - 1", mutator: "ArithmeticOperator"), source:)

    assert_equal "+ 1", found.survivors("lib/rate.rb").first.original
  end

  def test_a_change_across_lines_is_read_from_its_first_line_to_its_last
    source = "if a\n  b\nend\n"
    mutant = {
"mutatorName" => "BlockStatement",
"replacement" => "",
"status" => "NoCoverage",
"location" => { "start" => { "line" => 1, "column" => 1 }, "end" => { "line" => 3, "column" => 4 } },
}
    found = Mutation::Report.parse(JSON.generate("files" => { "lib/a.rb" => { "source" => source, "mutants" => [mutant] } }))

    assert_equal "if a\n  b\nend", found.uncovered("lib/a.rb").first.original
  end

  def test_a_report_holds_each_file_it_lists_and_a_file_it_lacks_is_at_zero
    found = report(mutant("Survived"))

    assert_equal Mutation::Counts.new(uncovered: 0, survived: 0), found.counts("lib/other.rb")
    refute_includes found.files, "lib/other.rb"
  end

  def test_reports_are_read_from_files_and_the_later_one_wins_for_a_file_in_both
    Dir.mktmpdir do |dir|
      paths = [%w[one Survived], %w[two Killed]].map do |name, status|
        File.join(dir, "#{name}.json").tap do |path|
          File.write(path, JSON.generate("files" => { "lib/rate.rb" => { "source" => SOURCE, "mutants" => [mutant(status)] } }))
        end
      end

      assert_equal 0, Mutation::Report.read(*paths).counts("lib/rate.rb").survived
      assert_equal 1, Mutation::Report.read(*paths.reverse).counts("lib/rate.rb").survived
    end
  end

  def test_no_report_is_a_report_of_no_file
    assert_empty Mutation::Report.read.files
  end

  def test_text_that_is_no_report_is_an_error_that_says_so
    error = assert_raises(Mutation::Error) { Mutation::Report.parse("not json", from: "tmp/x.json") }

    assert_match(%r{\Atmp/x\.json is no Stryker \(for Ruby\) report: }, error.message)
    assert_raises(Mutation::Error) { Mutation::Report.parse("[]") }
  end
end
