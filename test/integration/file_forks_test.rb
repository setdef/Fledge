# frozen_string_literal: true

require_relative "../test_helper"
require "open3"

# What tasks/file_forks.rb does with the test files it is given: it runs
# each in a process forked from one that has loaded the test helper, so
# that nothing one file leaves in memory reaches another's tests, and it
# fails when any file's tests fail, as rake test does.
class FileForksTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  TEST_HELPER = File.join(ROOT, "test", "test_helper.rb")

  def setup
    skip "this Ruby can't fork, so the check runs the unit tests through rake test here" unless Process.respond_to?(:fork)
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
  end

  # The path of a test file whose class holds +body+, after +head+.
  def write_test(name, body, head: "")
    File.join(@dir, "#{name}_test.rb").tap do |path|
      File.write(path, "require #{TEST_HELPER.inspect}\n#{head}class #{name.capitalize}Test < Minitest::Test\n#{body}\nend\n")
    end
  end

  # What the runner prints for +files+, run as the check runs it, and
  # whether it passed.
  def forks(*files, env: {})
    out, status = Open3.capture2e(env, RbConfig.ruby, "-w", "-I#{File.join(ROOT, 'lib')}", "-I#{File.join(ROOT, 'test')}", File.join(ROOT, "tasks", "file_forks.rb"),
      *files, chdir: ROOT)
    [out, status.success?]
  end

  def test_files_whose_tests_pass_pass_with_the_counts_of_them_all
    out, passed = forks(write_test("steady", "  def test_it = assert(true)"), write_test("level", "  def test_it = assert(true)\n  def test_too = skip('later')"))

    assert passed, out
    assert_includes out, "2 files, 3 runs, 2 assertions, 0 failures, 0 errors, 1 skips"
  end

  def test_a_file_whose_test_fails_fails_the_run_and_says_why
    out, passed = forks(write_test("steady", "  def test_it = assert(true)"), write_test("broken", "  def test_it = assert(false, 'the archive publishes nothing')"))

    refute passed
    assert_includes out, "the archive publishes nothing"
    assert_includes out, "2 files, 2 runs, 2 assertions, 1 failures, 0 errors, 0 skips"
  end

  def test_a_file_that_fails_to_load_fails_the_run_and_is_named
    broken = write_test("unloadable", "  def test_it = assert(true)", head: "raise 'broken as it loads'\n")
    out, passed = forks(write_test("steady", "  def test_it = assert(true)"), broken)

    refute passed
    assert_includes out, "broken as it loads"
    assert_includes out, "#{broken}: its process ended with status 1 before its tests reported"
  end

  # In one process, the second file would see what the first left as it
  # loaded.
  def test_nothing_a_file_leaves_in_memory_reaches_another_files_tests
    first = write_test("first", "  def test_it = assert(true)", head: "$left_by_the_first_file = true\n")
    out, passed = forks(first, write_test("second", "  def test_it = assert_nil($left_by_the_first_file)"))

    assert passed, out
  end

  # test_readers_test.rb loads two other test files for their classes.
  def test_a_file_that_loads_another_test_file_runs_only_its_own_tests
    other = write_test("other", "  def test_it = assert(true)")
    out, passed = forks(other, write_test("loading", "  def test_it = assert(OtherTest)", head: "require #{other.inspect}\n"))

    assert passed, out
    assert_includes out, "2 files, 2 runs, 2 assertions"
  end

  def test_every_file_runs_with_the_seed_given_and_the_run_prints_it
    out, passed = forks(write_test("seeded", "  def test_it = assert_equal(4321, Minitest.seed)"), env: { "SEED" => "4321" })

    assert passed, out
    assert_includes out, "--seed 4321"
  end
end
