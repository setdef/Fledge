# frozen_string_literal: true

require_relative "test_helper"

# What the pages and the command's help say of the oldest Linux an app runs
# on, held to the one list of it (Fledge::Platform::LINUX_FLOORS), so that
# a change of a floor changes each place that speaks of it.
class LinuxFloorPagesTest < Minitest::Test
  ROOT = File.expand_path("..", __dir__)

  def page(path) = File.read(File.join(ROOT, path))

  # The cells of each row of +text+'s tables that begins with +platform+.
  def rows(text, platform)
    text.lines.grep(/\A\| `#{platform}` \|/).map { |line| line.split("|").map(&:strip).drop(1) }
  end

  def test_the_platforms_page_gives_each_runtimes_floor
    text = page("docs/reference/platforms.md")
    Fledge::Platform::LINUX_FLOORS.each do |platform, floors|
      listed = rows(text, platform).select { |row| row[1].match?(/\A(?:default|opt-in)/) }
      found = listed.flat_map { |_, runtimes, glibc, libstdcxx, systems| runtimes.split(" and ").map { |runtime| [runtime, [glibc, libstdcxx, systems]] } }.to_h

      assert_equal %w[default opt-in], found.keys, platform
      floors.values.zip(found.values).each do |floor, (glibc, libstdcxx, systems)|
        assert_equal floor.glibc, glibc, platform
        assert_equal floor.libstdcxx.map { |family, version| "`#{family}_#{version}`" }.join(" and "), libstdcxx, platform
        assert_includes systems, floor.distribution, platform
      end
    end
  end

  # A row for each desktop gives the default runtime's floor first, and the
  # opt-in runtime's where it differs.
  def test_the_platforms_pages_first_table_gives_the_floors
    Fledge::Platform::LINUX_FLOORS.each do |platform, floors|
      runs_on = rows(page("docs/reference/platforms.md"), platform).first.fetch(2)

      assert_equal floors.values.map(&:glibc).uniq, runs_on.scan(/\d+\.\d+/), platform
    end
  end

  def test_the_readme_and_the_help_name_each_floor_and_no_other
    glibcs = Fledge::Platform::LINUX_FLOORS.values.flat_map(&:values).map(&:glibc).uniq.sort
    readme = page("README.md").lines.grep(/\A\| Linux, glibc \|/).join
    help = page("exe/fledge")[/A -linux app runs on Linux.*?An\n/m].to_s

    assert_equal glibcs, readme.scan(/\d\.\d+/).uniq.sort
    assert_equal glibcs, help.scan(/\d\.\d+/).uniq.sort
  end
end
