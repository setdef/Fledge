# frozen_string_literal: true

require_relative "../test_helper"
require "open3"
require "rbconfig"
require "tmpdir"

# exe/fledge as a person runs it: a process of its own, with its own
# standard streams and exit status. test/cli_test.rb covers each
# argument in process.
class ExeTest < Minitest::Test
  EXE = File.expand_path("../../exe/fledge", __dir__)
  LIB = File.expand_path("../../lib", __dir__)

  # Runs exe/fledge with warnings on, and returns its standard output,
  # standard error, and exit status. On Windows a process writes its
  # standard streams in text mode, ending lines with CRLF; the lines are
  # what matter here, so they are compared with LF endings everywhere.
  def run_fledge(*argv, ruby_options: [])
    out, err, status = Open3.capture3(RbConfig.ruby, "-W", *ruby_options, "-I", LIB, EXE, *argv)
    [out.gsub("\r\n", "\n"), err.gsub("\r\n", "\n"), status]
  end

  def test_help_prints_the_header_and_succeeds
    out, err, status = run_fledge("--help")

    assert_predicate status, :success?, err
    assert_empty err
    assert_includes out, "fledge - Ship a Ruby app to people who don't use Ruby"
    assert_includes out, "EXIT STATUS"
  end

  # A person whose locale is not UTF-8 (LANG=C, say) gets a US-ASCII
  # default external encoding; -E sets it the same way on every system.
  # The header holds non-ASCII text, so reading it in the default
  # encoding raised "invalid byte sequence in US-ASCII".
  def test_help_prints_under_a_locale_that_is_not_utf_8
    out, err, status = run_fledge("--help", ruby_options: ["-E", "US-ASCII"])

    assert_predicate status, :success?, err
    assert_empty err
    assert_includes out.b, "\xC2\xA9 2026 Example, Inc.".b
  end

  def test_version_prints_the_version
    out, err, status = run_fledge("--version")

    assert_predicate status, :success?, err
    assert_equal "fledge #{Fledge::VERSION}\n", out
  end

  def test_a_bare_fledge_prints_the_help_to_standard_error_with_status_two
    out, err, status = run_fledge

    assert_equal 2, status.exitstatus
    assert_empty out
    assert_includes err, "fledge - Ship a Ruby app to people who don't use Ruby"
    assert_includes err, "EXIT STATUS"
  end

  def test_build_without_an_app_exits_with_status_one
    Dir.mktmpdir do |dir|
      out, err, status = run_fledge("build", dir)

      assert_equal 1, status.exitstatus
      assert_empty out
      assert_equal "fledge build: #{dir} is a folder with no main.rb, and its project names no one program to ship. " \
        "Build the program you run, such as fledge build #{File.join(dir, 'exe', 'my_app')}.\n", err
    end
  end
end
