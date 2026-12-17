# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../../tasks/integration_check"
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
end
