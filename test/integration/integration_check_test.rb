# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../../tasks/integration_check"
require_relative "../../tasks/test_passes"
require "stringio"

# What the fast check before a push does with the integration tests it
# runs (tasks/integration_check.rb): its step runs each file through
# rake test:integration, fails when one fails, and says which file skipped
# tests and what this computer lacked, so that the person pushing knows
# only CI runs them. Each test runs the step as the check does, in a lane
# of ParallelRuns, on real files through a child rake.
class IntegrationCheckTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  TEST_HELPER = File.join(ROOT, "test", "test_helper.rb")

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # The path of a test file holding +body+ in a test of its own.
  def write_test(name, body)
    File.join(@dir, "#{name}_test.rb").tap do |path|
      File.write(path, "require #{TEST_HELPER.inspect}\nclass #{name.capitalize}Test < Minitest::Test\n  def test_it\n#{body}\n  end\nend\n")
    end
  end

  # The check runs from the checkout, where its rake finds the Rakefile.
  def check(*files)
    out = StringIO.new
    result = Dir.chdir(ROOT) { ParallelRuns.new(out:, grouped: false).run_lanes([[IntegrationCheck.new(files:).job]]).first }
    @passed = result.passed
    out.string
  end

  def test_files_that_pass_pass_and_say_nothing_was_skipped
    out = check(write_test("steady", "    assert true"))

    assert @passed
    assert_includes out, "1 runs, 1 assertions, 0 failures, 0 errors, 0 skips"
    refute_includes out, "only CI"
  end

  def test_a_file_whose_test_fails_fails_the_check
    out = check(write_test("steady", "    assert true"), write_test("broken", "    assert false, 'the archive publishes nothing'"))

    refute @passed
    assert_includes out, "the archive publishes nothing"
  end

  def test_a_file_whose_tests_skip_names_the_file_and_what_this_computer_lacks
    out = check(write_test("steady", "    assert true"), write_test("windowed", "    skip 'no Simulator on this computer'"))

    assert @passed
    assert_includes out, "windowed_test.rb: 1 of 1 tests skipped, so only CI runs them: no Simulator on this computer"
    refute_includes out, "steady_test.rb:"
  end

  # A test that calls Platform.find, and starts a Ruby, as a test starts
  # fledge build, that calls Platform.local; the record keys both to the
  # test's file.
  def test_the_code_a_test_and_its_child_processes_run_is_written_down_under_its_file
    child = <<~RUBY
      ruby = [RbConfig.ruby, "-I", #{File.join(ROOT, 'lib').inspect}, "-e", "require 'fledge'; Fledge::Runtimes::EXTENSION; Fledge::Platform.local"]
      assert system(*ruby)
      assert Fledge::Platform.find("x86_64-linux")
    RUBY
    used = File.join(@dir, "used")
    Dir.mkdir(used)
    test = write_test("used", child)
    Dir.chdir(ROOT) { ParallelRuns.new(out: StringIO.new, grouped: false).run_lanes([[IntegrationCheck.new(files: [test], used_code: used).job]]) }
    use = TestPasses::Use.new(used)
    code = use.code(test)

    assert_equal [test], use.passed
    lines = code.fetch("lib/fledge/platform.rb").map(&:first)
    assert_includes lines, Fledge::Platform.method(:find).source_location[1], "Platform.find, in the test"
    assert_includes lines, Fledge::Platform.method(:local).source_location[1], "Platform.local, in the child"
    assert_includes code, "lib/fledge/runtimes.rb"
  end

  # The use of a run of +body+ as the test of a file of its own.
  def use_of(body)
    used = File.join(@dir, "used")
    Dir.mkdir(used)
    test = write_test("used", body)
    Dir.chdir(ROOT) { ParallelRuns.new(out: StringIO.new, grouped: false).run_lanes([[IntegrationCheck.new(files: [test], used_code: used).job]]) }
    [TestPasses::Use.new(used), test]
  end

  # Kernel#open and File.new open a file without IO's methods.
  def test_a_ruby_file_opened_by_file_new_or_open_is_read
    use, test = use_of("    File.new(#{File.join(ROOT, 'tasks', 'fast_check.rb').inspect}).close\n    open(#{File.join(ROOT, 'tasks', 'test_tiers.rb').inspect}, &:gets)")

    assert_empty ["tasks/fast_check.rb", "tasks/test_tiers.rb"] - use.read(test)
  end

  def test_a_file_whose_test_fails_is_not_written_down_as_passed
    used = File.join(@dir, "used")
    Dir.mkdir(used)
    test = write_test("broken", "    assert false")
    Dir.chdir(ROOT) { ParallelRuns.new(out: StringIO.new, grouped: false).run_lanes([[IntegrationCheck.new(files: [test], used_code: used).job]]) }

    assert_empty TestPasses::Use.new(used).passed
  end

  def test_the_skips_of_a_file_are_written_down_under_its_file
    used = File.join(@dir, "used")
    Dir.mkdir(used)
    test = write_test("windowed", "    skip 'no Simulator on this computer'")
    Dir.chdir(ROOT) { ParallelRuns.new(out: StringIO.new, grouped: false).run_lanes([[IntegrationCheck.new(files: [test], used_code: used).job]]) }
    use = TestPasses::Use.new(used)

    assert_equal({ "no Simulator on this computer" => 1 }, use.skips(test))
    assert_equal 1, use.tests(test)
  end
end
