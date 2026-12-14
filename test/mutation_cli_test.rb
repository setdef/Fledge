# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/mutation_fakes"
require_relative "../tasks/mutation"

# The command line of tasks/mutation.rb (tasks/mutation/cli.rb), in a
# repository of the test's own, with a Stryker that answers a report.
class MutationCLITest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    %w[lib/fledge/archive.rb lib/fledge/run_paths.rb test/archive_test.rb].each do |path|
      FileUtils.mkdir_p(File.dirname(File.join(@dir, path)))
      File.write(File.join(@dir, path), "x")
    end
    File.write(File.join(@dir, Mutation::Record::PATH), "")
    @out = StringIO.new
    @err = StringIO.new
    @bases = []
  end

  def teardown = FileUtils.rm_rf(@dir)

  def command(*argv, json: MutationFakes.report({}), changed: %w[lib/fledge/run_paths.rb])
    @stryker = MutationFakes::Stryker.new(json)
    cli = Mutation::CLI.new(root: @dir, out: @out, err: @err, stryker: @stryker, changed: -> (base) { (@bases << base) && changed })
    cli.call(argv)
  end

  def test_changed_covers_the_files_the_commits_change_and_asks_for_the_base_it_is_given
    assert_equal 0, command("--changed", "--base", "origin/trunk")
    assert_equal [%w[lib/fledge/run_paths.rb]], @stryker.calls.map { |call| call[:files] }
    assert_equal ["origin/trunk"], @bases
  end

  def test_changed_with_no_base_leaves_the_base_to_the_fast_check
    command("--changed")

    assert_equal [nil], @bases
  end

  def test_changed_covers_the_file_a_changed_unit_test_is_named_for
    command("--changed", changed: %w[test/archive_test.rb])

    assert_equal [%w[lib/fledge/archive.rb]], @stryker.calls.map { |call| call[:files] }
  end

  def test_all_covers_every_file_of_lib
    command("--all")

    assert_equal [%w[lib/fledge/archive.rb lib/fledge/run_paths.rb]], @stryker.calls.map { |call| call[:files] }
  end

  def test_a_shard_covers_its_part_of_lib
    command("--shard", "2/2")

    assert_equal 1, @stryker.calls.first[:files].size
  end

  def test_files_named_are_covered
    command("lib/fledge/archive.rb")

    assert_equal [%w[lib/fledge/archive.rb]], @stryker.calls.map { |call| call[:files] }
  end

  def test_the_report_goes_where_out_says_and_the_concurrency_is_passed_on
    command("--all", "--out", "kept/report.json", "--concurrency", "3")

    assert_equal [File.join(@dir, "kept", "report.json"), 3], [@stryker.calls.first[:out], @stryker.calls.first[:concurrency]]
  end

  def test_the_report_is_kept_in_tmp_mutation_by_default
    command("--all")

    assert_equal File.join(@dir, "tmp", "mutation", "report.json"), @stryker.calls.first[:out]
  end

  def test_recording_writes_the_record
    File.write(File.join(@dir, Mutation::Record::PATH), "lib/fledge/archive.rb: {uncovered: 2, survived: 0}\n")

    status = command("--all", "--record", json: MutationFakes.report("lib/fledge/archive.rb" => [%w[NoCoverage]]))

    assert_equal 0, status
    assert_includes File.read(File.join(@dir, Mutation::Record::PATH)), "lib/fledge/archive.rb: {uncovered: 1, survived: 0}"
  end

  def test_a_verdict_of_a_file_that_differs_is_exit_1
    assert_equal 1, command("--all", json: MutationFakes.report("lib/fledge/archive.rb" => [%w[Survived]]))
  end

  def test_reports_given_stand_in_for_a_run
    path = File.join(@dir, "earlier.json")
    File.write(path, MutationFakes.report({}))

    assert_equal 0, command("--all", "--report", path)
    assert_empty @stryker.calls
  end

  def test_no_scope_is_a_usage_error_that_prints_the_usage
    assert_equal 2, command
    assert_includes @err.string, "name the files to try, or --changed, --all, or --shard"
    assert_includes @err.string, "usage: ruby tasks/mutation.rb"
  end

  def test_an_option_that_does_not_exist_and_a_shard_that_is_no_shard_are_usage_errors
    assert_equal 2, command("--everything")
    assert_includes @err.string, "invalid option: --everything"
    assert_equal 2, command("--shard", "two")
  end

  def test_a_shard_outside_the_shards_is_an_error_that_says_so
    assert_equal 1, command("--shard", "3/2")
    assert_includes @err.string, "❌ shard 3 of 2 is none of the shards"
  end

  def test_a_file_that_is_no_file_of_lib_is_an_error_that_says_so
    assert_equal 1, command("docs/guide.md")
    assert_includes @err.string, "❌ docs/guide.md is no Ruby file of lib/"
  end

  def test_a_fast_check_with_no_base_is_an_error_that_says_so
    cli = Mutation::CLI.new(root: @dir, out: @out, err: @err, stryker: MutationFakes::Stryker.new(""), changed: -> (_) { raise FastCheck::Error, "no base to check the commits since" })

    assert_equal 1, cli.call(%w[--changed])
    assert_equal "❌ no base to check the commits since\n", @err.string
  end
end
