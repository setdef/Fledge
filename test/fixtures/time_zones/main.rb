# frozen_string_literal: true

# The time zone probe: what Time answers for fixed instants in named
# zones, and what zonedata, a gem written for the tests that carries zone
# rules as data files in its gem folder, answers when it converts a time
# between two named zones.
#
# It prints, as the parity probe does, "FLEDGE-PARITY " and a JSON object
# of facts, then a line of the object's SHA-256. tasks/parity.rb builds
# this app and runs it against bundle exec ruby main.rb, and
# tasks/mobile_parity.rb runs it on each phone, against the desktop's
# bundle exec ruby main.rb.
#
# It uses nothing but Ruby's standard library and zonedata.

require "digest/sha2"
require "json"
require "zonedata"

# The instants, in seconds since the epoch, on each side of a change of
# offset: for New York, the two changes of 2026 (spring and fall); for
# Kathmandu, Nepal's change from +05:30 to +05:45 on 1986-01-01; for
# Tokyo, which has no change, the same two instants as New York's
# spring.
INSTANTS = {
  "America/New_York" => [1_772_953_199, 1_772_953_200, 1_793_512_799, 1_793_512_800],
  "Asia/Tokyo" => [1_772_953_199, 1_772_953_200],
  "Asia/Kathmandu" => [504_901_799, 504_901_800],
}.freeze

# What Time answers for +instant+ under the zone ENV["TZ"] names.
def local_time(instant)
  time = Time.at(instant).utc.localtime
  [time.utc_offset, time.zone, time.dst?, time.strftime("%F %T %z %Z")].join(" ")
end

# Each zone's answers, with ENV["TZ"] set to it for each, and unset after.
def times_in_named_zones
  INSTANTS.to_h do |zone, instants|
    ENV["TZ"] = zone
    [zone, instants.map { |instant| "#{instant}: #{local_time(instant)}" }]
  end
ensure
  ENV.delete("TZ")
end

# What zonedata answers, from the files RubyGems finds in its gem folder.
def zone_data_answers
  {
    "zonedata's zones" => ZoneData.names,
    "zonedata's version" => Gem.loaded_specs.fetch("zonedata").version.to_s,
    "a time converted between two named zones" => [
      ZoneData.convert(Time.utc(2026, 7, 1, 8, 0, 0), from: "America/New_York", to: "Asia/Kathmandu"),
      ZoneData.convert(Time.utc(2026, 12, 1, 8, 0, 0), from: "America/New_York", to: "Asia/Tokyo"),
      ZoneData.convert(Time.utc(1985, 12, 31, 23, 59, 59), from: "Asia/Kathmandu", to: "America/New_York"),
      ZoneData.convert(Time.utc(1986, 1, 1, 0, 15, 0), from: "Asia/Kathmandu", to: "America/New_York"),
    ],
  }
end

json = JSON.generate({ **times_in_named_zones, **zone_data_answers })
puts "FLEDGE-PARITY #{json}"
puts "FLEDGE-PARITY-SHA256 #{Digest::SHA256.hexdigest(json)}"
