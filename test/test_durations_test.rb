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

  # What Minitest's --verbose prints on one computer, with no job or step
  # in front of a line to say the platform.
  def test_a_computers_own_output_is_read_as_the_platform_it_is_given
    durations = TestDurations.new({ "FooTest" => "test/foo_test.rb" })
    durations.add("FooTest#test_a = 1.00 s = .\nFooTest#test_b = 2.50 s = .\nunrelated line\nBarTest#test_c = 9.00 s = .\n", 0, platform: "x64-mingw-ucrt")
    durations.add("FooTest#test_a = 7.00 s = .\n", 1, platform: "x64-mingw-ucrt")

    assert_equal({ "x64-mingw-ucrt" => { "test/foo_test.rb" => 5.3 } }, durations.medians)
  end

  def test_a_platform_s_new_seconds_replace_its_files_and_leave_the_others
    old = { "x86_64-linux" => { "test/a_test.rb" => 1.0 }, "x64-mingw-ucrt" => { "test/b_test.rb" => 2.0, "test/a_test.rb" => 9.0 } }
    merged = TestDurations.merge(old, { "x64-mingw-ucrt" => { "test/a_test.rb" => 3.0, "test/c_test.rb" => 4.0 } })

    assert_equal({ "x64-mingw-ucrt" => { "test/a_test.rb" => 3.0, "test/b_test.rb" => 2.0, "test/c_test.rb" => 4.0 }, "x86_64-linux" => { "test/a_test.rb" => 1.0 } }, merged)
  end

  def test_a_class_is_found_in_its_file
    assert_equal "test/test_durations_test.rb", TestDurations.classes(File.expand_path("..", __dir__)).fetch("TestDurationsTest")
  end

  ROOT = File.expand_path("..", __dir__)

  def with_seconds = YAML.safe_load_file(File.join(__dir__, "durations.yml")).values.flat_map(&:keys).uniq

  def test_every_file_with_seconds_is_a_test_file_that_exists
    assert_empty with_seconds.reject { |path| File.file?(File.join(ROOT, path)) }
  end

  def test_most_test_files_have_seconds_on_some_platform
    files = Dir.glob("test/**/*_test.rb", base: ROOT)

    assert_operator with_seconds.size, :>=, files.size / 2
  end
end
