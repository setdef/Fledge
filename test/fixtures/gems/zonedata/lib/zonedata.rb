# frozen_string_literal: true

# Zone rules from the data files in this gem's own folder, found through
# RubyGems as tzinfo finds tzinfo-data's, and a conversion of a wall-clock
# time from one named zone to another.
module ZoneData
  VERSION = "1.0.0"

  # The rules in force from one instant on.
  Period = Struct.new(:from, :offset, :dst, :abbreviation)

  # One zone's rules, read from its file.
  class Zone
    def initialize(periods) = @periods = periods

    # The period in force at +instant+, a number of seconds since the epoch.
    def period_at(instant) = @periods.reverse_each.find { |period| period.from <= instant }

    # The instant at which a clock in this zone showed +wall+, as seconds
    # since the epoch of a clock that shows UTC, or nil when it never did.
    def instant_of(wall)
      @periods.filter_map do |period|
        instant = wall - period.offset
        instant if period_at(instant).equal?(period)
      end.first
    end

    # What a clock in this zone shows at +instant+.
    def show(instant)
      period = period_at(instant)
      "#{Time.at(instant, in: period.offset).strftime('%F %T %z')} #{period.abbreviation}, #{period.dst ? 'daylight' : 'standard'} time"
    end
  end

  # The folder of data files, in the gem folder RubyGems says holds this gem.
  def self.folder = File.join(Gem::Specification.find_by_name("zonedata").gem_dir, "data")

  # The names of the zones the gem has files for.
  def self.names = Dir.glob("*/*", base: folder).sort

  # The Zone named +name+, such as "Asia/Tokyo".
  def self.zone(name)
    rows = File.readlines(File.join(folder, name), chomp: true).grep_v(/\A#/).map(&:split)
    Zone.new(rows.map do |from, offset, dst, abbreviation|
      Period.new((from == "-") ? -Float::INFINITY : Integer(from), Integer(offset), dst == "1", abbreviation)
    end)
  end

  # What a clock in +to+ shows when a clock in +from+ shows +wall+, a Time
  # whose UTC fields are the first clock's.
  def self.convert(wall, from:, to:)
    instant = zone(from).instant_of(wall.to_i) or raise ArgumentError, "#{from} never showed #{wall.strftime('%F %T')}"
    zone(to).show(instant)
  end
end
