# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/xcodegen"

# What a test that writes an iOS project does for want of XcodeGen
# (test/support/xcodegen.rb): it skips, unless FLEDGE_REQUIRE_XCODEGEN is
# set, as CI's macOS leg sets it, and then it fails, so a leg that ran
# none of them cannot pass.
class XcodeGenRequiredTest < Minitest::Test
  # A test run by hand: what its needs_xcodegen raises.
  class Writer < Minitest::Test
    include XcodeGenRequired
  end

  # What the block raised with PATH set to +path+, and
  # FLEDGE_REQUIRE_XCODEGEN to +required+, or nothing.
  def raised(path, required)
    saved = ENV.values_at("PATH", "FLEDGE_REQUIRE_XCODEGEN")
    ENV["PATH"] = path
    ENV["FLEDGE_REQUIRE_XCODEGEN"] = required
    yield Writer.new("writer")
    nil
  rescue Minitest::Assertion => e
    e
  ensure
    ENV["PATH"], ENV["FLEDGE_REQUIRE_XCODEGEN"] = saved
  end

  def test_a_test_skips_for_want_of_xcodegen_unless_the_variable_asks
    Dir.mktmpdir do |empty|
      skipped = raised(empty, nil, &:needs_xcodegen)
      failed = raised(empty, "1", &:needs_xcodegen)

      assert_instance_of Minitest::Skip, skipped
      assert_equal "this computer has no XcodeGen", skipped.message
      assert_instance_of Minitest::Assertion, failed
      assert_equal "this computer has no XcodeGen", failed.message
    end
  end

  # Whether a computer has an executable by that name is the platform's
  # to say, so this test says it has.
  def test_a_test_goes_on_with_xcodegen_whether_or_not_the_variable_asks
    writer = Class.new(Writer) { def xcodegen? = true }

    [nil, "1"].each { |required| assert_nil raised(ENV.fetch("PATH"), required) { |_| writer.new("writer").needs_xcodegen } }
  end
end
