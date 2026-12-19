# frozen_string_literal: true

# What the iOS integration tests share
# (test/integration/mobile_extensions_build_test.rb,
# test/integration/mobile_extensions_project_test.rb, and
# test/integration/mobile_default_gems_test.rb): on a computer that is
# not a Mac, or without the iOS runtime rake runtime[ios] writes, CMake,
# or Rust's iOS targets, the tests that need it skip, unless
# FLEDGE_REQUIRE_IOS is set, as CI's macOS leg sets it for its iOS
# integration tests step, where a skip would pass a step that ran none of them.
module IOSRequired
  def ios_missing(message)
    ENV["FLEDGE_REQUIRE_IOS"] ? flunk(message) : skip(message)
  end

  # The Simulator device of +family+ that this process's tests share
  # (IOSSimulators); asking for it starts its boot, so ask before the
  # test builds its app.
  def simulator(family) = IOSSimulators.shared.of(family)
end

# The iOS Simulator devices that a test process shares: the first test
# that asks for a family's device creates it and starts its boot, which
# runs while that test builds its app; every later test finds it booted;
# and the process shuts down and deletes each when its tests have run
# (Minitest.after_run). A Mac's Simulator devices belong to the account,
# which every run on the Mac shares, so each is named with this process's
# ID, and only the process that made one deletes it.
class IOSSimulators
  # The devices of this process, as the tests ask for them.
  def self.shared = (@shared ||= new.tap { |simulators| Minitest.after_run { simulators.dispose_all } })

  # +create+ makes a device (MobileParity::IOS::Device.create); +pid+ is
  # in each device's name.
  def initialize(create: MobileParity::IOS::Device.method(:create), pid: Process.pid)
    @create = create
    @pid = pid
    @devices = {}
  end

  # The device of +family+, which is created the first time it is asked
  # for.
  def of(family)
    @devices[family] ||= @create.call(family, label: "fledge-test-#{family}-#{@pid}")
  end

  # Shuts down and deletes every device this has made.
  def dispose_all
    @devices.each_value(&:dispose)
    @devices.clear
  end
end
