# frozen_string_literal: true

require_relative "test_helper"
require_relative "precompiled_gems_test"
require_relative "visual_c_runtime_test"

# What a test that TestReaders.need skips leaves of its own teardown: on a
# computer with no tool that reads a format, a skip is all it reports.
class TestReadersTest < Minitest::Test
  def test_a_test_skipped_for_want_of_a_reader_has_no_teardown_error
    assert_only_skipped VisualCRuntimeTest, "test_carries_nothing_when_nothing_needs_it"
  end

  def test_a_precompiled_gems_test_skipped_for_want_of_a_reader_has_no_teardown_error
    assert_only_skipped PrecompiledGemsTest, "test_each_systems_build_ships_with_the_libraries_it_carries"
  end

  # Runs +name+ of +test_class+ on a computer whose readers read nothing,
  # and asserts that its only result is a skip.
  private def assert_only_skipped(test_class, name)
    cache = TestReaders.instance_variable_get(:@all) || (TestReaders.all && TestReaders.instance_variable_get(:@all))
    kept = cache.dup
    required = ENV.delete("FLEDGE_REQUIRE_READERS")
    cache[FakeRuntime.real] = Fledge::Binary::Readers.new(commands: {}, install: "none")
    result = test_class.new(name).run

    assert_equal [Minitest::Skip], result.failures.map(&:class)
  ensure
    cache&.replace(kept)
    ENV["FLEDGE_REQUIRE_READERS"] = required if required
  end
end
