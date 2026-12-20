# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../../tasks/test_passes"
require "open3"

# Which test files the check before a push runs again
# (tasks/test_passes.rb), in a repository git makes, after a run
# whose use of code is written as tasks/used_code.rb writes it: one
# process loads both test files and lib/a.rb, t_test.rb runs A#x, and
# u_test.rb runs its own test and loads lib/b.rb.
class TestPassesTest < Minitest::Test
  A = "class A\n  LIMIT = 1\n\n  def x = 1\n\n  def y = 2\nend\n"
  U = "class U\n  def test_it = 1\nend\n"
  TESTS = %w[test/integration/t_test.rb test/integration/u_test.rb].freeze

  def setup
    @root = Dir.mktmpdir
    @used = Dir.mktmpdir
    write(".gitignore" => "/tmp/\n", "lib/a.rb" => A, "lib/b.rb" => "B = 1\n", "data.txt" => "1\n", "README.md" => "hi\n",
      TESTS[0] => "# t\n", TESTS[1] => U)
    git("init", "--quiet")
    git("add", "--all")
  end

  def teardown
    FileUtils.rm_rf([@root, @used])
  end

  def git(*)
    _, err, status = Open3.capture3("git", *, chdir: @root)
    assert_predicate status, :success?, err
  end

  def write(files)
    files.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(@root, path)))
      File.write(File.join(@root, path), content)
    end
  end

  # The passes of the integration tier, or, with @whole set, of one that
  # holds a test whose reads no record shows to every file, as the unit
  # tier does.
  def passes(environment: "here") = TestPasses.new(root: @root, store: TestPasses::INTEGRATION, environment:, ignored: -> (path) { path == "README.md" }, whole: @whole)

  # Writes a run's use of code: +extra+ lines for t_test.rb's process,
  # and t_test.rb's result.
  def use(result: "passed", extra: [], notes: "")
    File.write(File.join(@used, "10-notes.txt"), "tests 1 #{TESTS[0]}\nresult #{result} #{TESTS[0]}\ntests 1 #{TESTS[1]}\nresult passed #{TESTS[1]}\n#{notes}")
    File.write(File.join(@used, "10-1.txt"), "pid 10\ntest \nload #{TESTS[0]}\nload #{TESTS[1]}\nload lib/a.rb\n")
    File.write(File.join(@used, "10-2.txt"), ["pid 10", "test #{TESTS[0]}", "load lib/a.rb", "ran 4 2 lib/a.rb", *extra].join("\n"))
    File.write(File.join(@used, "11-1.txt"), "pid 11\ntest #{TESTS[1]}\nload lib/a.rb\nload lib/b.rb\nran 2 2 #{TESTS[1]}\n")
  end

  def recorded(**)
    use(**)
    record = passes
    assert record.record(@used, before: record.files)
  end

  # A skip of t_test.rb's, as tasks/used_code_tests.rb notes it.
  def skip_note(message) = "skipped #{JSON.generate([TESTS[0], message])}\n"

  def running(environment: "here") = TESTS.select { |test| passes(environment:).runs?(test) }

  def test_a_file_without_a_pass_runs
    assert_equal TESTS, running
  end

  def test_a_file_that_passed_on_the_same_inputs_is_reused
    recorded

    assert_empty running
  end

  def test_a_file_of_two_classes_passes_once_the_tests_of_both_have
    use
    File.write(File.join(@used, "10-notes.txt"), "tests 1 #{TESTS[0]}\ntests 1 #{TESTS[0]}\nresult passed #{TESTS[0]}\n")

    assert_empty TestPasses::Use.new(@used).passed

    File.write(File.join(@used, "10-notes.txt"), "result passed #{TESTS[0]}\n", mode: "a")

    assert_equal TESTS.first(1), TestPasses::Use.new(@used).passed
  end

  def test_a_file_that_failed_runs_again
    recorded(result: "failed")

    assert_equal TESTS.first(1), running
  end

  def test_an_edit_in_a_method_runs_only_the_files_that_ran_it
    recorded
    write("lib/a.rb" => A.sub("def y = 2", "def y = 3"))

    assert_empty running

    write("lib/a.rb" => A.sub("def x = 1", "def x = 5"))

    assert_equal TESTS.first(1), running
  end

  def test_an_edit_outside_the_methods_runs_every_file_that_loaded_it
    recorded
    write("lib/a.rb" => A.sub("LIMIT = 1", "LIMIT = 2"))

    assert_equal TESTS, running
  end

  def test_an_edit_to_data_runs_every_file
    recorded
    write("data.txt" => "2\n")

    assert_equal TESTS, running
  end

  def test_a_new_file_runs_every_file
    recorded
    write("lib/c.rb" => "C = 1\n")

    assert_equal TESTS, running
  end

  def test_an_edit_to_a_file_no_integration_test_reads_runs_none
    recorded
    write("README.md" => "hello\n")

    assert_empty running
  end

  def test_an_edit_to_another_test_files_test_runs_only_that_file
    recorded
    write(TESTS[1] => U.sub("1", "2"))

    assert_equal TESTS.last(1), running
  end

  def test_a_test_added_to_a_file_runs_that_file
    recorded
    write(TESTS[1] => U.sub("end\n", "\n  def test_new = 3\nend\n"))

    assert_includes running, TESTS[1]
  end

  def test_a_code_file_deleted_runs_the_files_that_loaded_it
    recorded
    File.delete(File.join(@root, "lib/b.rb"))

    assert_equal TESTS.last(1), running
  end

  def test_a_file_that_lists_folders_of_code_runs_when_a_code_file_goes
    recorded(extra: ["lists"])
    File.delete(File.join(@root, "lib/b.rb"))

    assert_equal TESTS, running
  end

  # A test that lists a folder can read what it finds in ways no record
  # shows, as RubyVM::InstructionSequence.compile_file does.
  def test_a_file_that_lists_folders_of_code_runs_after_an_edit_inside_any_method_where_its_tier_holds_it_to_every_file
    @whole = true
    recorded(extra: ["lists"])
    write("lib/a.rb" => A.sub("def y = 2", "def y = 3"))

    assert_equal TESTS.first(1), running
  end

  # Only a folder that holds a Ruby file can show a test code it didn't
  # load.
  def test_a_file_that_lists_a_folder_without_ruby_runs_only_as_a_file_that_lists_none_would
    @whole = true
    write("config/a.yml" => "a: 1\n")
    git("add", "--all")
    recorded(extra: ["lists config"])
    write("lib/a.rb" => A.sub("def y = 2", "def y = 3"))

    assert_empty running
  end

  # git ls-files --eol, run in the repository, reads every file's bytes.
  def test_a_file_that_started_a_process_about_the_repository_runs_after_any_edit_where_its_tier_holds_it_to_every_file
    @whole = true
    recorded(extra: ["starts"])
    write("lib/a.rb" => A.sub("class A", "# The letter A.\nclass A"))

    assert_equal TESTS.first(1), running
  end

  def test_the_integration_tier_holds_a_file_that_started_a_process_to_its_record
    recorded(extra: ["starts"])
    write("lib/a.rb" => A.sub("class A", "# The letter A.\nclass A"))

    assert_empty running
  end

  def test_a_file_that_read_code_as_text_runs_when_its_text_changes
    recorded(extra: ["read lib/b.rb"])
    write("lib/b.rb" => "B = 1 # one\n")

    assert_equal TESTS.first(1), running
  end

  def test_another_environment_runs_every_file
    recorded

    assert_equal TESTS, running(environment: "elsewhere")
  end

  # A FLEDGE_REQUIRE_* variable turns a skip into a failure, so a pass
  # with skips holds only while every FLEDGE_ variable is as it was.
  def test_a_variable_of_fledges_changes_the_environment
    path = { "PATH" => "/bin" }

    refute_equal TestPasses.environment(nil, path), TestPasses.environment(nil, path.merge("FLEDGE_REQUIRE_ANDROID" => "1"))
    assert_equal TestPasses.environment(nil, path), TestPasses.environment(nil, path.merge("TERM_SESSION_ID" => "2"))
  end

  def test_a_file_edited_during_the_run_records_nothing
    use
    record = passes
    before = record.files
    write("data.txt" => "2\n")

    refute record.record(@used, before:)
    assert_equal TESTS, running
  end

  def test_a_reused_file_lists_the_skips_its_pass_had_as_a_run_does
    recorded(notes: skip_note("no Simulator") + skip_note("no runtime"))

    assert_empty running
    assert_equal ["#{TESTS[0]}: 1 of 1 tests skipped, so only CI runs them: no Simulator", "#{TESTS[0]}: 1 of 1 tests skipped, so only CI runs them: no runtime"], passes.skipped(TESTS)
  end

  def test_a_reused_file_that_skipped_nothing_lists_nothing
    recorded

    assert_empty passes.skipped(TESTS)
  end

  def test_a_pass_recorded_without_skips_runs_again_so_that_its_skips_are_listed
    recorded(notes: skip_note("no Simulator"))
    store = File.join(@root, TestPasses::INTEGRATION)
    File.write(store, JSON.generate(JSON.parse(File.read(store)).transform_values { |record| record.except("skips") }))

    assert_equal TESTS, running
  end
end
