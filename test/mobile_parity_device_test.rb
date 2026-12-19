# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/ios"
require_relative "../tasks/mobile_parity"

# The Simulator device that tests share (MobileParity::IOS::Device), with
# simctl replaced by a recorder, so that no Mac or Simulator is needed:
# the order of simctl's commands is what the tests check.
class MobileParityDeviceTest < Minitest::Test
  # Stands in for MobileParity::IOS::Device::Simctl: records each command,
  # and answers the way simctl does for the ones that Device reads.
  class Recorder
    Finished = Struct.new(:success) do
      def success? = success
    end

    attr_reader :commands

    # +runtimes+ is what simctl lists, as Hashes; +set_up+, the device
    # types that Xcode set up for each runtime, as identifiers; +orphaned+,
    # whether the process of the boot is already gone when it is waited for;
    # and +failing+, the names of the commands that fail, which #capture
    # raises for and #run returns false for.
    def initialize(boot_succeeds: true, runtimes: [MobileParityDeviceTest.runtime("26.0", %w[iPhone-17])], set_up: %w[iPhone-17], orphaned: false, failing: [])
      @failing = failing
      @commands = []
      @boot_succeeds = boot_succeeds
      @runtimes = runtimes
      @set_up = set_up
      @orphaned = orphaned
    end

    def capture(*command)
      @commands << command
      raise "xcrun simctl #{command.join(' ')} failed" if @failing.include?(command.first)

      case command.first(2)
      when %w[list runtimes]
        JSON.generate("runtimes" => @runtimes)
      when %w[list devices]
        JSON.generate("devices" => @runtimes.to_h do |runtime|
          [runtime.fetch("identifier"), @set_up.map { |type| { "deviceTypeIdentifier" => MobileParityDeviceTest.type(type).fetch("identifier") } }]
        end)
      else "UDID-1\n"
      end
    end

    def run(*command)
      @commands << command
      !@failing.include?(command.first)
    end

    def start(*command)
      @commands << command
      4242
    end

    def wait(pid)
      @commands << [:wait, pid]
      raise Errno::ECHILD if @orphaned

      Finished.new(@boot_succeeds)
    end
  end

  # A runtime as simctl lists it, of +version+, with a device type of the
  # family in each +types+ name ("iPad-13" is an iPad).
  def self.runtime(version, types, platform: "iOS", available: true)
    {
"platform" => platform,
"isAvailable" => available,
"version" => version,
"identifier" => "com.apple.CoreSimulator.SimRuntime.#{platform}-#{version.tr('.', '-')}",
"supportedDeviceTypes" => types.map { |type| type(type) },
}
  end

  def self.type(name)
    { "productFamily" => name.start_with?("iPad") ? "iPad" : "iPhone", "identifier" => "com.apple.CoreSimulator.SimDeviceType.#{name}" }
  end

  def test_creating_a_device_names_it_and_starts_its_boot_without_waiting_for_it
    simctl = Recorder.new
    device = MobileParity::IOS::Device.create("iPhone", label: "fledge-test-iPhone-1", simctl:)

    assert_equal "UDID-1", device.udid
    assert_equal "iPhone (iPhone-17, iOS-26-0)", device.name
    assert_equal [%w[create fledge-test-iPhone-1 com.apple.CoreSimulator.SimDeviceType.iPhone-17 com.apple.CoreSimulator.SimRuntime.iOS-26-0], %w[bootstatus UDID-1 -b]],
      simctl.commands.reject { |command| command.first == "list" }
    refute_includes simctl.commands, [:wait, 4242]
  end

  def test_ready_waits_for_the_boot_once
    simctl = Recorder.new
    device = MobileParity::IOS::Device.create("iPhone", label: "x", simctl:)
    2.times { device.ready }

    assert_equal 1, simctl.commands.count([:wait, 4242])
  end

  def test_ready_fails_each_time_when_the_boot_failed
    device = MobileParity::IOS::Device.create("iPhone", label: "x", simctl: Recorder.new(boot_succeeds: false))

    2.times { assert_raises(RuntimeError) { device.ready } }
  end

  def test_install_and_uninstall_name_the_device
    simctl = Recorder.new
    device = MobileParity::IOS::Device.new("UDID-9", "iPhone", simctl:)
    device.install("/work/App.app")
    device.uninstall("com.example.App")

    assert_equal [%w[install UDID-9 /work/App.app], %w[uninstall UDID-9 com.example.App]], simctl.commands
  end

  def test_disposing_shuts_the_device_down_and_deletes_it_and_reaps_the_boot
    simctl = Recorder.new
    device = MobileParity::IOS::Device.create("iPhone", label: "x", simctl:)
    simctl.commands.clear
    device.dispose

    assert_equal [%w[shutdown UDID-1], %w[delete UDID-1], [:wait, 4242]], simctl.commands
  end

  def test_the_devices_of_a_process_are_created_once_for_a_family_and_disposed_together
    disposed = []
    made = []
    create = lambda do |family, label:|
      made << [family, label]
      Struct.new(:family) { define_method(:dispose) { disposed << family } }.new(family)
    end
    simulators = IOSSimulators.new(create:, pid: 77)

    assert_same simulators.of("iPhone"), simulators.of("iPhone")
    simulators.of("iPad")
    simulators.dispose_all

    assert_equal [%w[iPhone fledge-test-iPhone-77], %w[iPad fledge-test-iPad-77]], made
    assert_equal %w[iPhone iPad], disposed
    simulators.dispose_all

    assert_equal %w[iPhone iPad], disposed, "a device is disposed of once"
  end

  def test_the_newest_available_ios_runtime_is_the_one_the_device_is_made_for
    runtimes = [
      self.class.runtime("26.5", %w[iPhone-17]),
      self.class.runtime("26.10", %w[iPhone-17]),
      self.class.runtime("27.0", %w[iPhone-17], available: false),
      self.class.runtime("30.0", %w[iPhone-17], platform: "tvOS"),
    ]
    simctl = Recorder.new(runtimes:)
    MobileParity::IOS::Device.create("iPhone", label: "x", simctl:)

    assert_equal "com.apple.CoreSimulator.SimRuntime.iOS-26-10", simctl.commands.find { |command| command.first == "create" }.last
  end

  def test_a_device_type_that_xcode_set_up_is_preferred_to_the_first_and_the_last
    runtimes = [self.class.runtime("26.0", %w[iPhone-16 iPhone-17 iPhone-18])]
    simctl = Recorder.new(runtimes:, set_up: %w[iPhone-17])
    MobileParity::IOS::Device.create("iPhone", label: "x", simctl:)

    assert_equal "com.apple.CoreSimulator.SimDeviceType.iPhone-17", simctl.commands.find { |command| command.first == "create" }[2]
  end

  def test_the_last_device_type_of_the_family_is_used_when_xcode_set_up_none
    runtimes = [self.class.runtime("26.0", %w[iPhone-16 iPad-12 iPhone-18 iPad-13])]
    simctl = Recorder.new(runtimes:, set_up: [])
    MobileParity::IOS::Device.create("iPad", label: "x", simctl:)

    assert_equal "com.apple.CoreSimulator.SimDeviceType.iPad-13", simctl.commands.find { |command| command.first == "create" }[2]
  end

  def test_a_mac_without_an_ios_runtime_or_a_device_type_of_the_family_cannot_make_a_device
    error = assert_raises(RuntimeError) do
      MobileParity::IOS::Device.create("iPhone", label: "x", simctl: Recorder.new(runtimes: [self.class.runtime("26.0", %w[iPhone-17], available: false)]))
    end

    assert_equal "this Mac has no iOS Simulator runtime", error.message

    error = assert_raises(RuntimeError) do
      MobileParity::IOS::Device.create("iPad", label: "x", simctl: Recorder.new)
    end

    assert_equal "com.apple.CoreSimulator.SimRuntime.iOS-26-0 supports no iPad", error.message
  end

  def test_a_boot_that_failed_says_which_device_did_not_boot
    device = MobileParity::IOS::Device.create("iPhone", label: "x", simctl: Recorder.new(boot_succeeds: false))

    assert_equal "the Simulator device UDID-1 (iPhone (iPhone-17, iOS-26-0)) did not boot", assert_raises(RuntimeError) { device.ready }.message
  end

  def test_disposing_a_device_whose_boot_was_waited_for_waits_for_nothing_more
    simctl = Recorder.new
    device = MobileParity::IOS::Device.create("iPhone", label: "x", simctl:)
    device.ready
    simctl.commands.clear
    device.dispose

    assert_equal [%w[shutdown UDID-1], %w[delete UDID-1]], simctl.commands
  end

  def test_an_app_that_would_not_install_is_an_error_and_one_that_would_not_uninstall_is_not
    assert_raises(RuntimeError) { MobileParity::IOS::Device.new("UDID-9", "iPhone", simctl: Recorder.new(failing: %w[install])).install("/work/App.app") }

    assert_equal false, MobileParity::IOS::Device.new("UDID-9", "iPhone", simctl: Recorder.new(failing: %w[uninstall])).uninstall("com.example.App")
  end

  def test_a_device_that_would_not_shut_down_or_be_deleted_is_no_error
    simctl = Recorder.new(failing: %w[shutdown delete])
    device = MobileParity::IOS::Device.create("iPhone", label: "x", simctl:)
    simctl.commands.clear
    device.dispose

    assert_equal [%w[shutdown UDID-1], %w[delete UDID-1], [:wait, 4242]], simctl.commands
  end

  def test_disposing_a_device_that_never_started_booting_waits_for_nothing
    simctl = Recorder.new
    MobileParity::IOS::Device.new("UDID-9", "iPhone", simctl:).dispose

    assert_equal [%w[shutdown UDID-9], %w[delete UDID-9]], simctl.commands
  end

  def test_disposing_a_device_whose_boot_process_is_already_gone_still_shuts_it_down_and_deletes_it
    simctl = Recorder.new(orphaned: true)
    device = MobileParity::IOS::Device.create("iPhone", label: "x", simctl:)
    simctl.commands.clear

    assert_nil device.dispose
    assert_equal [%w[shutdown UDID-1], %w[delete UDID-1], [:wait, 4242]], simctl.commands
  end

  # Stands in for a MobileParity::IOS::Device that IOS#on_simulator runs
  # on, and writes each step into +events+.
  class Booted
    attr_reader :name

    def initialize(events, boots: true)
      @events = events
      @boots = boots
      @name = "iPhone (x)"
    end

    def udid = "UDID-1"

    def ready
      @events << :ready
      raise "did not boot" unless @boots
    end

    def install(bundle) = @events << [:install, bundle]
    def uninstall(identifier) = @events << [:uninstall, identifier]
    def dispose = @events << :dispose
  end

  APPS = {
    MobileParity::App.new(path: "a", name: "A", identifier: "com.example.A", prints: nil) => "/work/A.app",
    MobileParity::App.new(path: "b", name: "B", identifier: "com.example.B", prints: nil) => "/work/B.app",
  }.freeze

  def test_on_a_device_it_is_given_each_app_is_installed_run_and_uninstalled_in_turn_and_the_device_is_kept
    events = []
    results = ios(events).on_simulator("iPhone", APPS, timeout: 7, device: Booted.new(events)) do |app, logged, name|
      events << [:checked, app.name, logged, name]
      app.name == "A"
    end

    assert_equal false, results
    assert_equal [
      :ready,
      [:install, "/work/A.app"],
      [:launch, "UDID-1", "A", 7],
      [:checked, "A", :logged, "iPhone (x)"],
      [:uninstall, "com.example.A"],
      [:install, "/work/B.app"],
      [:launch, "UDID-1", "B", 7],
      [:checked, "B", :logged, "iPhone (x)"],
      [:uninstall, "com.example.B"],
], events
  end

  def test_every_check_passing_is_what_on_simulator_returns
    assert_equal true, ios([]).on_simulator("iPhone", APPS, device: Booted.new([])) { true }
  end

  def test_an_app_is_uninstalled_when_its_check_raises_and_the_error_goes_on
    events = []
    error = assert_raises(RuntimeError) { ios(events).on_simulator("iPhone", APPS, device: Booted.new(events)) { raise "the check failed" } }

    assert_equal "the check failed", error.message
    assert_equal [:ready, [:install, "/work/A.app"], [:launch, "UDID-1", "A", MobileParity::IOS::TIMEOUT], [:uninstall, "com.example.A"]], events
  end

  def test_a_device_it_makes_it_disposes_of_after_the_apps_ran
    events = []
    made = []
    with_created_devices(events, made) { ios(events).on_simulator("iPad", APPS) { true } }

    assert_equal [["iPad", "fledge-mobile-iPad"]], made
    assert_equal :dispose, events.last
    assert_equal 1, events.count(:dispose)
  end

  def test_a_device_it_makes_it_disposes_of_when_the_device_did_not_boot_and_when_a_check_raises
    events = []
    with_created_devices(events, [], boots: false) { assert_raises(RuntimeError) { ios(events).on_simulator("iPhone", APPS) { true } } }

    assert_equal %i[ready dispose], events

    events.clear
    with_created_devices(events, []) { assert_raises(RuntimeError) { ios(events).on_simulator("iPhone", APPS) { raise "the check failed" } } }

    assert_equal :dispose, events.last
  end

  def test_the_devices_of_a_process_are_one_object_that_is_disposed_of_when_the_tests_have_run
    registered = []
    original = Minitest.method(:after_run)
    kept = IOSSimulators.instance_variable_get(:@shared)
    IOSSimulators.instance_variable_set(:@shared, nil)
    Minitest.define_singleton_method(:after_run) { |&block| registered << block }

    assert_same IOSSimulators.shared, IOSSimulators.shared
    assert_equal 1, registered.size
  ensure
    Minitest.define_singleton_method(:after_run, original)
    IOSSimulators.instance_variable_set(:@shared, kept)
  end

  # An IOS whose launches log +events+, so that a test sees where each falls
  # among a device's steps.
  private def ios(events)
    MobileParity::IOS.new(runtimes: "unused", work: "unused", out: StringIO.new).tap do |ios|
      ios.define_singleton_method(:launch) do |udid, app, timeout|
        events << [:launch, udid, app.name, timeout]
        :logged
      end
    end
  end

  # Replaces Device.create, which makes a device of a Simulator, with one
  # that makes a Booted, and records the arguments in +made+.
  private def with_created_devices(events, made, boots: true)
    original = MobileParity::IOS::Device.method(:create)
    MobileParity::IOS::Device.define_singleton_method(:create) do |family, label:|
      made << [family, label]
      Booted.new(events, boots:)
    end
    yield
  ensure
    MobileParity::IOS::Device.define_singleton_method(:create, original)
  end
end
