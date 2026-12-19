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

    def initialize(boot_succeeds: true)
      @commands = []
      @boot_succeeds = boot_succeeds
    end

    def capture(*command)
      @commands << command
      case command.first(2)
      when %w[list runtimes]
        JSON.generate("runtimes" => [
{
"platform" => "iOS",
"isAvailable" => true,
"version" => "26.0",
"identifier" => "com.apple.CoreSimulator.SimRuntime.iOS-26-0",
"supportedDeviceTypes" => [{ "productFamily" => "iPhone", "identifier" => "com.apple.CoreSimulator.SimDeviceType.iPhone-17" }],
},
])
      when %w[list devices]
        JSON.generate("devices" => { "com.apple.CoreSimulator.SimRuntime.iOS-26-0" => [{ "deviceTypeIdentifier" => "com.apple.CoreSimulator.SimDeviceType.iPhone-17" }] })
      else "UDID-1\n"
      end
    end

    def run(*command)
      @commands << command
      true
    end

    def start(*command)
      @commands << command
      4242
    end

    def wait(pid)
      @commands << [:wait, pid]
      Finished.new(@boot_succeeds)
    end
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
end
