# frozen_string_literal: true

require_relative "test_helper"

# What the pages say of the oldest Linux an app runs on, held to the one
# list of glibc's (Fledge::Platform::LINUX_FLOORS) and to the oldest musl
# (Fledge::Platform::MUSL_MINIMUM), so that a change of either changes each
# place that speaks of it.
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

  # The releases of musl that +text+ gives.
  def musls(text) = text.scan(/musl (\d+\.\d+\.\d+)/).flatten.uniq

  def test_each_page_that_says_where_a_musl_app_runs_gives_the_oldest_musl
    platforms = page("docs/reference/platforms.md")
    %w[x86_64-linux-musl aarch64-linux-musl].each do |platform|
      assert_equal [Fledge::Platform::MUSL_MINIMUM], musls(rows(platforms, platform).first.fetch(2)), platform
    end
    {
      "the oldest Linux an app runs on" => platforms[/^### The oldest Linux an app runs on.*?(?=^## )/m],
      "README.md" => page("README.md").lines.grep(/\A\| Linux, musl \|/).join,
      "install-fledge.md" => page("docs/how-to/install-fledge.md").lines.grep(/\A\| Linux on .*musl/).join,
      "native-gems.md" => page("docs/how-to/native-gems.md")[/^## Linux with musl.*?(?=^## |\z)/m],
    }.each { |where, text| assert_equal [Fledge::Platform::MUSL_MINIMUM], musls(text), where }
  end

  def test_the_readme_names_each_floor_and_no_other
    glibcs = Fledge::Platform::LINUX_FLOORS.values.flat_map(&:values).map(&:glibc).uniq.sort
    readme = page("README.md").lines.grep(/\A\| Linux, glibc \|/).join

    assert_equal glibcs, readme.scan(/\d\.\d+/).uniq.sort
  end
end
