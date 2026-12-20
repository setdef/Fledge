# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../../tasks/test_passes"
require_relative "../../tasks/used_code"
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

  # The use of code that a run of +files+ writes, as the check records it
  # (tasks/used_code.rb), with no first process that runs no tests.
  def recorded(*files)
    used = File.join(@dir, "used")
    Dir.mkdir(used)
    out, passed = forks(*files, env: UsedCode.environment(used, runner: "none"))
    assert passed, out
    TestPasses::Use.new(used)
  end

  def test_what_each_files_tests_ran_is_written_down_under_that_file
    finds = write_test("finds", "  def test_it = assert(Fledge::Runtimes.file_name(Fledge::Platform.find('x86_64-linux')))")
    use = recorded(finds, write_test("plain", "  def test_it = assert(true)"))
    line = Fledge::Runtimes.method(:file_name).source_location[1]

    assert_equal [finds, File.join(@dir, "plain_test.rb")].sort, use.passed
    assert_includes use.code(finds).fetch("lib/fledge/runtimes.rb").map(&:first), line
    refute_includes use.code(File.join(@dir, "plain_test.rb")).fetch("lib/fledge/runtimes.rb").map(&:first), line
  end

  # git, a shell, or tar reads files that no record shows, so a process
  # a test starts in the checkout, or about a path in it, is written
  # down, and so is one a test file starts as it loads.
  def test_a_process_started_in_the_checkout_or_about_it_is_written_down
    started = {
      "system" => "  def test_it = assert(system('git', 'ls-files', chdir: #{ROOT.inspect}, out: File::NULL))",
      "open3" => "  def test_it = assert(Open3.capture2e('git', '-C', #{ROOT.inspect}, 'ls-files').last.success?)",
      "backquotes" => "  def test_it = Dir.chdir(#{ROOT.inspect}) { refute_empty `git ls-files` }",
      "kernel_system" => "  def test_it = assert(Kernel.system('git', 'ls-files', chdir: #{ROOT.inspect}, out: File::NULL))",
      "process_spawn" => "  def test_it = assert(Process.wait2(Process.spawn('git', 'ls-files', chdir: #{ROOT.inspect}, out: File::NULL)).last.success?)",
      "popen" => "  def test_it = assert(IO.popen(['cat', #{File.join(ROOT, 'lib', 'fledge.rb').inspect}], &:read))",
      "loading" => "  TRACKED = IO.popen(['git', 'ls-files'], chdir: #{ROOT.inspect}, &:read)\n  def test_it = refute_empty(TRACKED)",
    }.map { |name, body| write_test(name, body, head: "require 'open3'\n") }
    # This Ruby, with the record's variables, writes down what it reads.
    reader = write_test("reader", "  def test_it = assert(system(RbConfig.ruby, '-e', 'File.read(ARGV[0])', #{File.join(ROOT, 'tasks', 'fast_check.rb').inspect}))")
    # A build machine's temporary folder can sit beside the checkout, with
    # a name that starts with the checkout's.
    elsewhere = write_test("elsewhere", "  def test_it = assert(system('git', 'init', '-q', Dir.pwd) && system('true', #{"#{ROOT}.tmp/a".inspect}))")
    use = recorded(*started, elsewhere, reader)

    assert_equal [], started.reject { |test| use.starts?(test) }
    refute use.starts?(reader)
    assert_includes use.read(reader), "tasks/fast_check.rb"
    refute use.starts?(elsewhere), "fledge.gemspec's git ls-files, as Bundler sets up each process, counts for no test"
    assert_empty use.listed(elsewhere), "Bundler's search for gemspecs, as it sets up each process, counts for no test"
  end

  # A listing matters when what it finds can be code.
  def test_a_listing_of_a_folder_that_holds_ruby_is_written_down_and_of_one_that_holds_none_is_not
    code = write_test("code", "  def test_it = refute_empty(Dir.glob('tasks/*.rb', base: #{ROOT.inspect}))")
    workflows = write_test("workflows", "  def test_it = refute_empty(Dir.glob('.github/workflows/*.yml', base: #{ROOT.inspect}))")
    use = recorded(code, workflows)

    assert_equal [["tasks"], [".github/workflows"]], [use.listed(code), use.listed(workflows)]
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
