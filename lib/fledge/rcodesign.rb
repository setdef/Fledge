# frozen_string_literal: true

require "yaml"
require_relative "archive"
require_relative "code_resources"
require_relative "command"
require_relative "error"
require_relative "nsis"

module Fledge
  # Seals a Mac app's bundle ad hoc on a computer that isn't a Mac, with
  # rcodesign (indygreg/apple-platform-rs), the one class that knows that
  # program. It is pinned in PINS, fetched only by a build that needs it,
  # and unpacked in the build's work folder, so that nothing of it goes
  # into an app.
  #
  # rcodesign reads signing keys from configuration files and from
  # variables of the environment, so it is given an empty file in place of
  # the first and none of the second: an ad hoc signature takes no key.
  # <tt>--exclude=**</tt> leaves the programs and libraries inside the
  # bundle as they are, as codesign does without <tt>--deep</tt>.
  class Rcodesign # :nodoc:
    # The file that pins rcodesign's release for each computer.
    PINS = File.join(File.dirname(__FILE__), "rcodesign.yml")

    # What the variables of the environment that configure rcodesign
    # begin with.
    VARIABLES = /\ARCODESIGN_/i

    INSTALL = "Its releases are listed at https://github.com/indygreg/apple-platform-rs/releases."

    # How to have rcodesign where its download or its folder doesn't give
    # it.
    GUIDE = "https://github.com/setdef/Fledge/blob/trunk/docs/how-to/runtimes.md#rcodesign-for-a-mac-app"

    # The rcodesign for +computer+, a Fledge::Platform, fetched through
    # +runtimes+ (Fledge::Runtimes), unpacked into +work+, and run once, so
    # that a build stops before it writes the app when it can't seal it.
    # Raises Fledge::Error, which says what failed and what is left to do,
    # when rcodesign can't be had or can't run.
    def self.fetch(computer, runtimes:, work:, env: ENV, pins: PINS)
      advising(computer) do
        rcodesign = new(unpack(computer, runtimes:, work:, pins:), computer:, work:, env:)
        rcodesign.check
        rcodesign
      end
    end

    # The archive of rcodesign's build for +computer+, as +runtimes+ has it
    # or downloads it.
    def self.archive(computer, runtimes:, pins: PINS)
      pin = YAML.safe_load_file(pins).fetch("rcodesign")
      build = pin.fetch("hosts").fetch(build_for(computer))
      note = "rcodesign #{pin.fetch('version')} (#{format('%.1f MB', build.fetch('size') / 1_000_000.0)}), which seals a Mac app built without a Mac"
      runtimes.tool(build.fetch("url"), sha256: build.fetch("sha256"), note:)
    end

    # The path of the program of the build for +computer+, unpacked into
    # +work+.
    private_class_method def self.unpack(computer, runtimes:, work:, pins:)
      archive = archive(computer, runtimes:, pins:)
      folder = Archive.unpack(archive, into: File.join(work, "rcodesign"))
      name = Dir.glob("*/#{computer.executable('rcodesign')}", base: folder).first or
        raise Error, "#{archive} holds no #{computer.executable('rcodesign')}"
      File.join(folder, name)
    end

    # What the block returns. A Fledge::Error it raises gains what is left
    # to do on +computer+, where no app is written without rcodesign.
    def self.advising(computer)
      yield
    rescue Error => e
      redistributable = "rcodesign needs Microsoft's Visual C++ Redistributable for x64, which not every Windows computer has: " \
        "install it from #{Nsis::REDISTRIBUTABLES.fetch('x64-mingw-ucrt')}."
      left = "No app was written, since fledge seals a Mac app's bundle with rcodesign. Build again once this computer can " \
        "get and run it (#{GUIDE}), or build on a Mac."
      lines = [e.message.rstrip, (redistributable if computer.windows?), left] # : Array[String?]
      raise Error, lines.compact.join("\n")
    end

    # The key in PINS of the build that runs on +computer+. The builds for
    # Linux link musl statically, so they run with any C library, and
    # ARM64 Windows runs the x64 one by emulation, since rcodesign has no
    # build for it.
    def self.build_for(computer)
      return "x86_64-windows" if computer.windows?

      "#{computer.cpu}-#{computer.os}"
    end

    # The rcodesign at +program+, which runs on +computer+, in the folder
    # +work+.
    def initialize(program, computer:, work:, env: ENV)
      @program = program
      @computer = computer
      @work = work
      @env = env
    end

    # Runs rcodesign, to see that it runs. Raises Fledge::Error when it
    # doesn't.
    def check
      Command.run(@program, "--version", install: INSTALL)
    end

    # Signs +bundle+, a Fledge::MacBundle, ad hoc, which seals its files.
    # +unwritten+ is the links the bundle holds that this computer's disk
    # lacks, as a Hash of where each leads by its path in the bundle's
    # <tt>Contents</tt>: rcodesign can't list what it can't see, so they
    # are added to the list it wrote, and the bundle's program is signed
    # again, since its signature names that list by its hash.
    def call(bundle, unwritten: {})
      Rcodesign.advising(@computer) { seal(bundle, unwritten) }
    end

    private def seal(bundle, unwritten)
      sign("--exclude=**", bundle.path)
      return if unwritten.empty?

      contents = File.join(bundle.path, "Contents")
      resources = File.join(contents, "_CodeSignature", "CodeResources")
      File.binwrite(resources, CodeResources.with_links(File.binread(resources), unwritten))
      # Paths from Contents: rcodesign reads what stands before a colon in
      # these options' values, such as a Windows drive's letter, as the
      # file the value is for, and signs without it.
      sign("--binary-identifier", bundle.identifier, "--info-plist-file", "Info.plist",
        "--code-resources-file", "_CodeSignature/CodeResources", bundle.program.delete_prefix("#{contents}/"), from: contents)
    end

    # Runs <tt>rcodesign sign</tt> with +arguments+, and with no time stamp,
    # which only a certificate's signature takes and Apple's server gives.
    private def sign(*, from: @work)
      config = File.join(@work, "rcodesign.toml")
      File.write(config, "")
      cleared = @env.keys.grep(VARIABLES).to_h { |name| [name, nil] } # : Hash[String, String?]
      Command.run(@program, "sign", "--config-file", config, "--timestamp-url", "none", *, env: cleared, chdir: from, install: INSTALL)
    end
  end
end
