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
    # opt-in runtime; nil on Windows, where no file of a ruby says which
    # system it needs, since Outfit's files have the versions the linker
    # writes by default.
    def self.of(platform, opt_in:)
      return phone(platform.name) unless platform.is_a?(Platform)
      return musl(Platform::MUSL_MINIMUM) if platform.musl?

      macos = platform.macos_minimum
      return linux(platform.linux_floor(opt_in:)) unless macos

      new(system: "macOS", minimum: macos, evidence: "Mach-O file", reading: -> (folder) { needing_macos(folder) })
    end

    private_class_method def self.phone(name)
      return new(system: "iOS", minimum: IOS, evidence: "Mach-O file", reading: -> (folder) { needing_ios(folder) }) if name == "ios"

      new(system: "Android API", minimum: ANDROID_API.to_s, evidence: "AAR", reading: -> (folder) { needing_api(folder) })
    end

    private_class_method def self.musl(minimum)
      Musl.new(system: "musl", minimum:, evidence: "ELF file", reading: -> (folder) { lacked_by_musl(folder, minimum) })
    end

    private_class_method def self.linux(floor)
      floor && new(system: "glibc", minimum: floor.glibc, evidence: "ELF file", reading: -> (folder) { needing_glibc(folder) })
    end

    private_class_method def self.needing_glibc(folder)
      Binary.read(files(folder)).transform_values(&:glibc_minimum)
    end

    # The symbols that each ELF file of +folder+ takes from elsewhere and
    # that neither the C library of musl +release+ nor any file of +folder+
    # defines, by the file's path, as a list that is empty for a file that
    # takes none. A file with no dynamic symbols is left out.
    private_class_method def self.lacked_by_musl(folder, release)
      tables = files(folder).to_h { |path| [path, symbols(path)] }.compact
      defined = Set.new(File.readlines(File.join(__dir__.to_s, "musl-#{release}.symbols"), chomp: true))
      tables.each_value { |_, own| defined.merge(own) }
      tables.transform_values { |taken, _| taken.reject { |name| defined.include?(name) }.join(", ") }
    end

    private_class_method def self.symbols(path)
      Binary::Elf.symbols(File.binread(path), path) if Binary.format_of(File.binread(path, 8).to_s) == :elf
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

      late = late(needed)
      return if late.empty?

      "needs a newer #{system} than #{minimum}, the oldest that apps on #{apps} support: #{late.map { |path, found| "#{path} (#{found})" }.join(', ')}#{advice}"
    end

    # The files of +needed+ that don't run on the oldest system, with what
    # each needs.
    private def late(needed)
      needed.select { |_, version| Gem::Version.new(version) > Gem::Version.new(minimum) }
    end

    # musl's symbols have no versions, so what a file needs is the symbols
    # that the oldest musl lacks and the ruby doesn't define, which only a
    # newer musl could give.
    class Musl < self # :nodoc:
      private def late(needed)
        needed.reject { |_, lacked| lacked.to_s.empty? }
      end
    end
  end
end
