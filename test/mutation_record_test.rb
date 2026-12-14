# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/mutation"

# The record of each file's changes that no test runs and that every test
# passes (tasks/mutation/record.rb), in a folder of the test's own.
class MutationRecordTest < Minitest::Test
  def counts(uncovered, survived) = Mutation::Counts.new(uncovered:, survived:)

  def test_a_file_the_record_lacks_is_at_zero
    record = Mutation::Record.parse("lib/a.rb: {uncovered: 2, survived: 0}\n")

    assert_equal counts(2, 0), record.counts("lib/a.rb")
    assert_equal counts(0, 0), record.counts("lib/b.rb")
    assert_equal %w[lib/a.rb], record.files
  end

  def test_the_record_written_is_the_record_read
    record = Mutation::Record.new("lib/b.rb" => counts(0, 3), "lib/a.rb" => counts(1, 2))
    text = record.to_s

    assert_equal "lib/a.rb: {uncovered: 1, survived: 2}\nlib/b.rb: {uncovered: 0, survived: 3}\n", text.lines.grep_v(/\A#/).join
    assert_equal text, Mutation::Record.parse(text).to_s
    assert_equal record, Mutation::Record.parse(text)
  end

  def test_the_record_says_it_is_written_by_the_task_alone
    assert_match(%r{\A# Written by tasks/mutation\.rb \(rake mutation:record\)}, Mutation::Record.new({}).to_s)
  end

  def test_a_file_at_zero_is_left_out
    record = Mutation::Record.new("lib/a.rb" => counts(0, 0), "lib/b.rb" => counts(1, 0))

    assert_equal %w[lib/b.rb], record.files
  end

  def test_the_record_with_files_changed_leaves_the_others_and_drops_what_is_named
    record = Mutation::Record.new("lib/a.rb" => counts(1, 1), "lib/b.rb" => counts(2, 2), "lib/c.rb" => counts(3, 3))
    changed = record.with({ "lib/a.rb" => counts(0, 0), "lib/d.rb" => counts(0, 4) }, dropped: %w[lib/c.rb])

    assert_equal({ "lib/b.rb" => counts(2, 2), "lib/d.rb" => counts(0, 4) }, changed.to_h)
    assert_equal %w[lib/a.rb lib/b.rb lib/c.rb], record.files
  end

  def test_a_record_is_read_from_a_file_and_a_missing_one_says_how_to_make_it
    Dir.mktmpdir do |dir|
      path = File.join(dir, "record.yml")
      File.write(path, "lib/a.rb: {uncovered: 1, survived: 0}\n")

      assert_equal counts(1, 0), Mutation::Record.read(path).counts("lib/a.rb")
      error = assert_raises(Mutation::Error) { Mutation::Record.read(File.join(dir, "none.yml")) }

      assert_match(%r{\Ano #{Regexp.escape(File.join(dir, 'none.yml'))}: the first record comes from a run over all of lib/}, error.message)
    end
  end

  def test_a_record_that_is_not_a_mapping_of_counts_is_an_error
    [
      "- lib/a.rb\n",
      "lib/a.rb: 3\n",
      "lib/a.rb: {uncovered: 1}\n",
      "lib/a.rb: {uncovered: 1, survived: -1}\n",
      "lib/a.rb: {uncovered: 1, survived: 0, other: 1}\n",
      "lib/a.rb: {uncovered: one, survived: 0}\n",
].each do |text|
      error = assert_raises(Mutation::Error, text) { Mutation::Record.parse(text, from: "the record") }

      assert_match(/\Athe record holds no counts of uncovered and survived changes for each file: /, error.message, text)
    end
  end

  def test_an_empty_record_has_no_file
    assert_empty Mutation::Record.parse("# nothing yet\n").files
  end
end
