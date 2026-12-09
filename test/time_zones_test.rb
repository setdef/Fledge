# frozen_string_literal: true

require_relative "test_helper"
require "json"
require "open3"
require "rbconfig"
require "rubygems/installer"
require_relative "../tasks/fixture_gems"

# The time zone probe (test/fixtures/time_zones) and zonedata, the gem
# written for the tests whose data files it reads: what they answer
# wherever Ruby runs, and the shape of the report that the parity check
# (tasks/parity.rb) and the mobile check (tasks/mobile_parity.rb) compare.
# What Time answers in a named zone is the platform's, so the checks
# compare it with ruby main.rb on the same platform, and this test does
# not.
class TimeZonesTest < Minitest::Test
  FIXTURE = File.expand_path("fixtures/time_zones", __dir__)
  GEM = File.join(FIXTURE, "vendor", "cache", "zonedata-1.0.0.gem")

  # The report of main.rb run as a developer runs a script with a gem
  # installed: under a Ruby whose only gem is zonedata, in a plain
  # environment with no TZ.
  def report
    @report ||= Dir.mktmpdir do |gems|
      Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) { Gem::Installer.at(GEM, install_dir: gems, document: []).install }
      env = ENV.to_h.reject { |name, _| name.start_with?("RUBY", "GEM_", "BUNDLE_", "BUNDLER_") || name == "TZ" }
      out, err, status = Open3.capture3(env.merge("GEM_HOME" => gems, "GEM_PATH" => gems), RbConfig.ruby, "main.rb", chdir: FIXTURE, unsetenv_others: true)
      assert_predicate status, :success?, err
      out
    end
  end

  def facts = JSON.parse(report[/^FLEDGE-PARITY (.*)$/, 1])

  def test_the_report_is_a_line_of_json_and_a_line_of_its_digest
    json = report[/^FLEDGE-PARITY (.*)$/, 1]

    assert_equal "FLEDGE-PARITY-SHA256 #{Digest::SHA256.hexdigest(json)}\n", report.lines.last
  end

  def test_each_zone_is_asked_about_the_instants_on_each_side_of_a_change_of_offset
    times = facts.slice("America/New_York", "Asia/Tokyo", "Asia/Kathmandu")

    assert_equal ["1772953199", "1772953200", "1793512799", "1793512800"], times.fetch("America/New_York").map { |line| line[/\A\d+/] }
    assert_equal ["1772953199", "1772953200"], times.fetch("Asia/Tokyo").map { |line| line[/\A\d+/] }
    assert_equal ["504901799", "504901800"], times.fetch("Asia/Kathmandu").map { |line| line[/\A\d+/] }
  end

  def test_zonedata_is_found_through_rubygems_with_the_zones_its_files_hold
    assert_equal "1.0.0", facts.fetch("zonedata's version")
    assert_equal ["America/New_York", "Asia/Kathmandu", "Asia/Tokyo"], facts.fetch("zonedata's zones")
  end

  # 08:00 in New York in July, which is on daylight saving time, is 12:00
  # UTC, and Kathmandu is 5:45 ahead. Kathmandu's clock showed 23:59:59 and
  # then 00:15:00, since its offset changed from +05:30 to +05:45, so the
  # last two instants are one second apart.
  def test_zonedata_converts_a_time_between_two_named_zones
    assert_equal [
      "2026-07-01 17:45:00 +0545 +0545, standard time",
      "2026-12-01 22:00:00 +0900 JST, standard time",
      "1985-12-31 13:29:59 -0500 EST, standard time",
      "1985-12-31 13:30:00 -0500 EST, standard time",
    ], facts.fetch("a time converted between two named zones")
  end

  def test_every_data_file_is_in_the_gems_spec
    source = File.join(FixtureGems::SOURCES, "zonedata")

    assert_equal Dir.glob("data/*/*", base: source).sort, FixtureGems.spec("zonedata-1.0.0.gem").files.grep(%r{\Adata/}).sort
  end
end
