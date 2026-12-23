# frozen_string_literal: true

require "open3"
require "zip"
require_relative "../../lib/fledge/binary"
require_relative "../../lib/fledge/platform"
require_relative "../runtime_builder"

class PinCheck
  # The oldest system that Fledge's apps run on, on one platform, which a
  # ruby of Outfit's has to run on too: +system+ is what its versions
  # count (glibc, macOS), +minimum+ the oldest one apps support, and
  # +constant+ where Fledge says so. +evidence+ is the kind of file in a
  # ruby that says what it needs, and +reading+ takes the folder of an
  # unpacked ruby and Fledge::Binary::Readers, and gives what each such
  # file needs, by its path. +besides+ is what else a person changes with
  # the minimum.
  #
  #   oldest = PinCheck::OldestSystem.for("android", "default")
  #   oldest.problem(folder, readers:)   # => nil when the ruby runs on it
  class OldestSystem < Data.define(:system, :minimum, :constant, :evidence, :reading, :besides)
    # A Mach-O file's LC_BUILD_VERSION for an iPhone or the Simulator, as
    # objdump prints it, with the oldest iOS the file runs on.
    IOS_BUILD = /^ *cmd LC_BUILD_VERSION\n *cmdsize \d+\n *platform ios(?:simulator)?\n(?: *sdk \S+\n)? *minos (\S+)$/

    # An Android library's manifest, and the oldest API level in it, which
    # Gradle holds an app's minSdk to; and the level Android gives a
    # manifest with none.
    MANIFEST = "AndroidManifest.xml"
    MIN_SDK = /\bandroid:minSdkVersion="(\d+)"/
    ANY_SDK = "1"

    # The oldest system of +platform+'s +kind+ of runtime (default, optin);
    # nil where no file of a ruby says which system it needs: on musl
    # Linux, whose symbols have no versions, and on Windows, where Outfit's
    # files have the versions the linker writes by default.
    def self.for(platform, kind)
      case platform
      when "arm64-darwin" then macos
      when "ios" then ios
      when "android" then android
      else linux(Fledge::Platform::LINUX_FLOORS.dig(platform, kind.to_sym))
      end
    end

    private_class_method def self.linux(floor)
      floor && new(system: "glibc", minimum: floor.glibc, constant: "Fledge::Platform::LINUX_FLOORS", evidence: "ELF file",
        reading: -> (folder, readers) { RuntimeBuilder::GlibcRuntime.needing_glibc(folder, readers:) },
        besides: ", with its image in runtime/sources.yml's manylinux pin")
    end

    private_class_method def self.macos
      new(system: "macOS", minimum: Fledge::Platform::MACOS_MINIMUM, constant: "Fledge::Platform::MACOS_MINIMUM", evidence: "Mach-O file",
        reading: -> (folder, readers) { Fledge::Binary.read(files(folder), readers:).transform_values(&:macos_minimum) }, besides: "")
    end

    private_class_method def self.ios
      new(system: "iOS", minimum: RuntimeBuilder::Mobile::IOS_MINIMUM, constant: "RuntimeBuilder::Mobile::IOS_MINIMUM", evidence: "Mach-O file",
        reading: method(:needing_ios).to_proc, besides: ", with every other place that gives it")
    end

    private_class_method def self.android
      new(system: "Android API", minimum: RuntimeBuilder::Mobile::ANDROID_API.to_s, constant: "RuntimeBuilder::Mobile::ANDROID_API",
        evidence: "AAR", reading: -> (folder, _readers) { needing_api(folder) }, besides: ", with every other place that gives it")
    end

    # The iOS that each Mach-O file in +folder+ needs. Fledge::Binary reads
    # only the macOS a file needs, since no app that fledge build makes is
    # for a phone.
    private_class_method def self.needing_ios(folder, readers)
      machos = files(folder).select { |path| Fledge::Binary.format_of(File.binread(path, 8).to_s) == :macho }
      return {} if machos.empty?

      command = readers.commands.fetch(:macho) { raise "no tool on this computer reads Mach-O files, so nothing shows which iOS a ruby needs" }
      output, = Open3.capture2(command, *Fledge::Binary::Objdump.arguments, *machos)
      Fledge::Binary::Objdump.sections(output, machos).transform_values { |section| section[IOS_BUILD, 1] }
    end

    # The API level that each AAR in +folder+ needs.
    private_class_method def self.needing_api(folder)
      files(folder).select { |path| path.end_with?(".aar") }.to_h { |path| [path, Zip::File.open(path) { |aar| aar.read(MANIFEST) }[MIN_SDK, 1] || ANY_SDK] }
    end

    private_class_method def self.files(folder)
      Dir.glob("**/*", base: folder).sort.map { |path| File.join(folder, path) }.select { |path| File.file?(path) && !File.symlink?(path) }
    end

    # Why the ruby unpacked in +folder+ can't be in +runtime+; nil when it
    # can. A tool that reads none of its files, as one that refuses another
    # processor's would, proves nothing.
    def problem(folder, runtime, readers:)
      needed = reading.call(folder, readers).compact.transform_keys { |path| path.delete_prefix("#{folder}/") }
      return "has no #{evidence} that could be read, so nothing shows which #{system} it needs" if needed.empty?

      late = needed.select { |_, version| Gem::Version.new(version) > Gem::Version.new(minimum) }
      return if late.empty?

      "needs a newer #{system} than #{minimum}, the oldest that apps on #{runtime} support (#{constant}): " \
        "#{late.map { |path, version| "#{path} (#{version})" }.join(', ')}. " \
        "Raising it is a breaking change, which a person makes#{besides}, before this move"
    end
  end
end
