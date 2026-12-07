# frozen_string_literal: true

require_relative "test_helper"
require "stringio"
require_relative "support/quarantine"

# test/support/quarantine.rb sets one failed assertion aside on the
# platform it was seen on, and nothing else.
class QuarantineTest < Minitest::Test
  include Quarantine

  ARM64 = "aarch64-mingw-ucrt"

  def test_a_failed_assertion_on_its_platform_is_quarantined_with_where_it_failed
    error = assert_raises(Quarantine::Quarantined) do
      quarantined(issue: 289, on: ARM64, here: ARM64) { flunk "bash did not exit" }
    end

    assert_equal 289, error.issue
    assert_includes error.message, "bash did not exit"
    assert_includes error.message, "setdef/Fledge#289"
    assert_includes error.message, ARM64
    assert_equal "Quarantined", error.result_label
    assert_equal "Q", error.result_code
    assert_includes error.backtrace.join("\n"), "quarantine_test.rb"
  end

  def test_a_failed_assertion_on_another_platform_fails
    error = assert_raises(Minitest::Assertion) do
      quarantined(issue: 289, on: ARM64, here: "x64-mingw-ucrt") { flunk "bash did not exit" }
    end

    assert_instance_of Minitest::Assertion, error
    assert_equal "bash did not exit", error.message
  end

  def test_a_skip_and_an_error_in_the_block_are_not_quarantined
    assert_instance_of Minitest::Skip, raised { quarantined(issue: 289, on: ARM64, here: ARM64) { skip "no" } }
    assert_instance_of ArgumentError, raised { quarantined(issue: 289, on: ARM64, here: ARM64) { raise ArgumentError } }
  end

  def test_a_block_that_passes_returns_its_value
    assert_equal :done, quarantined(issue: 289, on: ARM64, here: ARM64) { :done }
  end

  def test_this_computers_platform_is_the_default_place
    error = assert_raises(Minitest::Assertion) { quarantined(issue: 289, on: "no-such-platform") { flunk "x" } }

    refute_kind_of Quarantine::Quarantined, error
    assert_raises(Quarantine::Quarantined) { quarantined(issue: 289, on: Gem::Platform.local.to_s) { flunk "x" } }
  end

  def test_a_run_with_only_a_quarantined_test_beside_passes_and_skips_passes
    reporter = report(result(Quarantine::Quarantined.new("odd", 289)), result(Minitest::Skip.new("s")), result)

    assert_predicate reporter, :passed?
  end

  def test_a_failure_or_an_error_beside_a_quarantined_test_fails_the_run
    refute_predicate report(result(Quarantine::Quarantined.new("odd", 289)), result(Minitest::Assertion.new("no"))), :passed?
    refute_predicate report(result(Quarantine::Quarantined.new("odd", 289)), result(Minitest::UnexpectedError.new(RuntimeError.new("x")))), :passed?
  end

  def test_the_summary_prints_a_quarantined_test_even_when_it_is_not_verbose
    io = StringIO.new
    report(result(Quarantine::Quarantined.new("odd\nmore", 289)), io:)

    assert_includes io.string, "Quarantined:\nFooTest#test_foo"
    assert_includes io.string, "odd\nmore"
    assert_includes io.string, "0 failures, 0 errors, 0 skips"
  end

  def test_a_github_actions_job_gets_an_annotation_for_each_quarantined_test_on_a_line_of_its_own
    io = StringIO.new
    with_env("GITHUB_ACTIONS" => "true") { report(result(Quarantine::Quarantined.new("odd\nmore", 289)), result, io:) }

    assert_includes io.string.lines, "::warning title=Quarantined test::FooTest#test_foo is quarantined for setdef/Fledge#289: odd\n"
    assert_equal 1, io.string.scan("::warning").size
  end

  def test_nothing_else_gets_an_annotation
    io = StringIO.new
    with_env("GITHUB_ACTIONS" => nil) { report(result(Quarantine::Quarantined.new("odd", 289)), io:) }

    refute_includes io.string, "::warning"
    io = StringIO.new
    with_env("GITHUB_ACTIONS" => "true") { report(result(Minitest::Assertion.new("no")), result(Minitest::Skip.new("s")), io:) }

    refute_includes io.string, "::warning"
  end

  # What the block raises: assert_raises passes a
  # Minitest::Assertion on, which is what a wrong quarantine would raise.
  private def raised
    yield
    nil
  rescue Minitest::Assertion, StandardError => error
    error
  end

  private def result(failure = nil)
    Minitest::Result.new("test_foo").tap do |each|
      each.klass = "FooTest"
      each.failures << failure if failure
    end
  end

  # A reporter that recorded +results+ and reported them, into +io+.
  private def report(*results, io: StringIO.new)
    Minitest::SummaryReporter.new(io, {}).tap do |reporter|
      reporter.start
      results.each { |each| reporter.record(each) }
      reporter.report
    end
  end

  private def with_env(values)
    was = values.keys.to_h { |name| [name, ENV.fetch(name, nil)] }
    ENV.update(values)
    yield
  ensure
    ENV.update(was)
  end
end
