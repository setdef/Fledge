# frozen_string_literal: true

require_relative "binary"
require_relative "platform"

module Fledge
  # The oldest system that Fledge's apps run on, on one platform, which a
  # ruby of Outfit's has to run on too: +system+ is what its versions count
  # (glibc, macOS), and +minimum+ the oldest one apps support. +evidence+ is
  # the kind of file in a ruby that says what it needs, and +reading+ takes
  # the folder of an unpacked ruby, and gives what each such file needs, by
  # its path.
  class OldestSystem < Data.define(:system, :minimum, :evidence, :reading) # :nodoc:
    # The oldest iOS that an app runs on.
    IOS = "15.0"

    # The oldest Android that an app runs on, by its API level: Android 14.
    ANDROID_API = 34

    # An Android library's manifest, and the oldest API level in it, which
    # Gradle holds an app's minSdk to; and the level Android gives a
    # manifest with none.
    MANIFEST = "AndroidManifest.xml"
    MIN_SDK = /\bandroid:minSdkVersion="(\d+)"/
    ANY_SDK = "1"

    # The oldest system of apps for +platform+ (a Fledge::Platform or
    # Fledge::MobilePlatform) on its default runtime, or with +opt_in+ on its
    # opt-in runtime; nil where no file of a ruby says which system it
    # needs: on musl Linux, whose symbols have no versions, and on Windows,
    # where Outfit's files have the versions the linker writes by default.
    def self.of(platform, opt_in:)
      return phone(platform.name) unless platform.is_a?(Platform)

      macos = platform.macos_minimum
      return linux(platform.linux_floor(opt_in:)) unless macos

      new(system: "macOS", minimum: macos, evidence: "Mach-O file", reading: -> (folder) { needing_macos(folder) })
    end

    private_class_method def self.phone(name)
      return new(system: "iOS", minimum: IOS, evidence: "Mach-O file", reading: -> (folder) { needing_ios(folder) }) if name == "ios"

      new(system: "Android API", minimum: ANDROID_API.to_s, evidence: "AAR", reading: -> (folder) { needing_api(folder) })
    end

    private_class_method def self.linux(floor)
      floor && new(system: "glibc", minimum: floor.glibc, evidence: "ELF file", reading: -> (folder) { needing_glibc(folder) })
    end

    private_class_method def self.needing_glibc(folder)
      Binary.read(files(folder)).transform_values(&:glibc_minimum)
    end

    private_class_method def self.needing_macos(folder)
      Binary.read(files(folder)).transform_values(&:macos_minimum)
    end

    private_class_method def self.needing_ios(folder)
      machos = files(folder).select { |path| Binary.format_of(File.binread(path, 8).to_s) == :macho }
      machos.to_h { |path| [path, Binary::Macho.ios_minimum(File.binread(path), path)] }
    end

    private_class_method def self.needing_api(folder)
      # rubyzip loads with the first AAR a build reads.
      require "zip"

      files(folder).select { |path| path.end_with?(".aar") }.to_h { |path| [path, Zip::File.open(path) { |aar| aar.read(MANIFEST) }[MIN_SDK, 1] || ANY_SDK] }
    end

    private_class_method def self.files(folder)
      Dir.glob("**/*", base: folder).sort.map { |path| File.join(folder, path) }.select { |path| File.file?(path) && !File.symlink?(path) }
    end

    # Why apps can't be built on the ruby unpacked in +folder+, as the end of
    # a sentence about it, whose subject comes before "needs a newer glibc";
    # nil when it runs on the oldest system. +apps+ is what the message says
    # they are on, and +advice+ ends it when the ruby needs a newer system.
    def problem(folder, apps, advice: "")
      needed = reading.call(folder).compact.transform_keys { |path| path.delete_prefix("#{folder}/") }
      return "has no #{evidence} that could be read, so nothing shows which #{system} it needs" if needed.empty?

      late = needed.select { |_, version| Gem::Version.new(version) > Gem::Version.new(minimum) }
      return if late.empty?

      "needs a newer #{system} than #{minimum}, the oldest that apps on #{apps} support: #{late.map { |path, version| "#{path} (#{version})" }.join(', ')}#{advice}"
    end
  end
end
