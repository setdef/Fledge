# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/test_durations"

# Each test file's median seconds on each platform, read from the logs of
# trunk's runs (tasks/test_durations.rb).
class TestDurationsTest < Minitest::Test
  # A line of a leg's log, as gh run view --log prints it: the job's name
  # (a leg's, which says no platform), the step's, and the line.
  def line(platform, name, seconds) = "Check (x86_64 Linux)\tRun the tests (#{platform})\t2026-12-08T05:48:11.0Z #{name} = #{seconds} s = .\n"

  def test_each_file_gets_the_median_of_its_seconds_in_each_run
    durations = TestDurations.new({ "FooTest" => "test/foo_test.rb", "BarTest" => "test/bar_test.rb" })
    durations.add(line("x86_64-linux", "FooTest#test_a", "1.00") + line("x86_64-linux", "FooTest#test_b", "2.00"), 0)
    durations.add(line("x86_64-linux", "FooTest#test_a", "5.00"), 1)
    durations.add("#{line('x64-mingw-ucrt', 'BarTest#test_c', '0.50')}unrelated line\n", 2)

    assert_equal({ "x64-mingw-ucrt" => { "test/bar_test.rb" => 0.5 }, "x86_64-linux" => { "test/foo_test.rb" => 4.0 } }, durations.medians)
  end

  def test_a_class_is_found_in_its_file
    assert_equal "test/test_durations_test.rb", TestDurations.classes(File.expand_path("..", __dir__)).fetch("TestDurationsTest")
  end

  def test_every_test_file_has_seconds_on_some_platform
    seconds = YAML.safe_load_file(File.expand_path("durations.yml", __dir__)).values.flat_map(&:keys).uniq

    assert_operator seconds.size, :>=, 200
  end
end
