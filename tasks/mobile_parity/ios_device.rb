# frozen_string_literal: true

require "json"
require "open3"

class MobileParity
  class IOS
    # A device of the iOS Simulator that a process made and deletes: made
    # and booted by Device.create, the apps installed on it and
    # uninstalled from it one at a time, and shut down and deleted by
    # #dispose. Every run on the Mac shares the account's devices, so a
    # process disposes only of the devices it made. The parity check makes
    # one for each family (IOS#on_simulator), called fledge-mobile-FAMILY
    # in every run, and the integration tests of a process share one for
    # each (IOSSimulators), whose name holds the process's ID.
    class Device
      # Runs xcrun's simctl, which drives the Simulator.
      class Simctl
        # What simctl printed, or an error when it failed.
        def capture(*command)
          out, status = Open3.capture2("xcrun", "simctl", *command)
          raise "xcrun simctl #{command.join(' ')} failed" unless status.success?

          out
        end

        # Whether simctl succeeded. A caller may ignore a failure that
        # matters to nobody, such as shutting down a device that isn't
        # booted.
        def run(*command) = system("xcrun", "simctl", *command, out: File::NULL, err: File::NULL)

        # The ID of a process that runs simctl while the caller goes on.
        def start(*command) = Process.spawn("xcrun", "simctl", *command, out: File::NULL)

        # How the process +pid+ that #start returned ended.
        def wait(pid) = Process.wait2(pid).last
      end

      # The device's ID, and a name for the check's messages.
      attr_reader :udid, :name

      # Makes a device of +family+ for the newest iOS runtime (see
      # .newest) called +label+, and starts its boot, which goes on
      # while the caller does other work; #ready waits for it.
      def self.create(family, label:, simctl: Simctl.new)
        runtime, device_type = newest(family, simctl)
        udid = simctl.capture("create", label, device_type, runtime).strip
        new(udid, "#{family} (#{device_type.split('.').last}, #{runtime.split('.').last})", simctl:).tap(&:boot)
      end

      # The newest available iOS runtime, and a device type of +family+
      # for it: that of the first simulator of the family Xcode set up
      # for the runtime, which is a current model, or else the last the
      # runtime supports.
      def self.newest(family, simctl)
        runtimes = JSON.parse(simctl.capture("list", "runtimes", "-j")).fetch("runtimes")
        runtime = runtimes.select { |candidate| candidate["platform"] == "iOS" && candidate["isAvailable"] }
          .max_by { |candidate| Gem::Version.new(candidate.fetch("version")) } or raise "this Mac has no iOS Simulator runtime"
        identifier = runtime.fetch("identifier")
        devices = JSON.parse(simctl.capture("list", "devices", "available", "-j")).fetch("devices").fetch(identifier, [])
        set_up = devices.map { |device| device.fetch("deviceTypeIdentifier") }
        types = runtime.fetch("supportedDeviceTypes").select { |candidate| candidate["productFamily"] == family }
        type = types.find { |candidate| set_up.include?(candidate.fetch("identifier")) } || types.last or
          raise "#{identifier} supports no #{family}"
        [identifier, type.fetch("identifier")]
      end
      private_class_method :newest

      def initialize(udid, name, simctl: Simctl.new)
        @udid = udid
        @name = name
        @simctl = simctl
      end

      # Starts booting the device, which boots it when it isn't booted.
      def boot
        @booting = @simctl.start("bootstatus", @udid, "-b")
      end

      # Waits until the device has booted, and fails when its boot
      # failed. It may be called again.
      def ready
        @booted ||= @simctl.wait(@booting)
        raise "the Simulator device #{@udid} (#{@name}) did not boot" unless @booted.success?
      end

      # Installs the app bundle +bundle+.
      def install(bundle) = @simctl.capture("install", @udid, bundle)

      # Removes the app +identifier+, so that the next one starts from a
      # device that holds no app of this run.
      def uninstall(identifier) = @simctl.run("uninstall", @udid, identifier)

      # Shuts the device down and deletes it, and reaps its boot's
      # process when nobody waited for it.
      def dispose
        @simctl.run("shutdown", @udid)
        @simctl.run("delete", @udid)
        @booted ||= @simctl.wait(@booting) if @booting
      rescue Errno::ECHILD
        nil
      end
    end
  end
end
