# frozen_string_literal: true

require "digest"
require "yaml"
require_relative "archive"
require_relative "command"
require_relative "error"
require_relative "kept_folder"
require_relative "linux_floor"

module Fledge
  # The compilers and linker that make a gem's extension for another platform
  # than the computer's: llvm-mingw (mstorsjo/llvm-mingw), pinned in PINS,
  # whose one download compiles for Windows, and, with the system's files
  # (Fledge::LinuxSystemFiles), for Linux.
  # This is the one class that knows where it comes from and how it is laid
  # out.
  #
  # Unpacking it takes longer than compiling most gems, so it is unpacked
  # once, beside its archive in the cache, and kept.
  class LlvmMingw # :nodoc:
    # The file that pins the release for each computer.
    PINS = File.join(File.dirname(__FILE__), "llvm_mingw.yml")

    # The oldest glibc the release's programs for Linux run on, by the
    # newest symbol version they need.
    GLIBC = "2.34"

    # What of the release stays packed: LLDB, clangd, and clang-tidy, and
    # the libraries for 32-bit processors, for which Fledge has no runtime.
    UNUSED = %w[
      */bin/clang-tidy*
      */bin/clangd*
      */bin/lldb*
      */lib/liblldb*
      */bin/liblldb*
      */armv7-w64-mingw32
      */i686-w64-mingw32
      */lib/clang/*/lib/windows/*-arm.a
      */lib/clang/*/lib/windows/*-i386*
    ].freeze

    # The import libraries by which a link would take the C++ library, its
    # unwinder, and the threads library as DLLs, which an app has only when
    # its runtime does. With them left packed, every link takes the static
    # libraries beside them, whichever tool runs it and with whatever flags.
    SHARED = %w[c++ unwind winpthread pthread].map { |name| "*/lib/lib#{name}.dll.a" }.freeze

    LEFT_PACKED = [*UNUSED, *SHARED].freeze

    # Why no build of the release runs on +computer+, a Fledge::Platform
    # with +glibc+ (default: this computer's), or +nil+ when one does.
    def self.problem(computer, glibc: LinuxFloor.local_glibc)
      return "llvm-mingw, which compiles gems for other platforms, has no build that runs on Linux with musl." if computer.musl?
      return unless computer.os == "linux" && glibc && Gem::Version.new(glibc) < Gem::Version.new(GLIBC)

      "llvm-mingw, which compiles gems for other platforms, needs glibc #{GLIBC} or newer, and this computer has glibc #{glibc}."
    end

    # What PINS has for one computer: the +version+ of the release, and the
    # +url+, +sha256+, and +size+ in bytes of its archive.
    class Pin < Data.define(:version, :url, :sha256, :size)
      # The Pin in the file +pins+ for +computer+.
      def self.of(computer, pins)
        pin = YAML.safe_load_file(pins).fetch("llvm-mingw-for-gems")
        build = pin.fetch("hosts").fetch(computer.name)
        new(version: pin.fetch("version"), url: build.fetch("url"), sha256: build.fetch("sha256"), size: build.fetch("size"))
      end

      # What a person is told of the download.
      def note
        "llvm-mingw #{version} (#{format('%.1f MB', size / 1_000_000.0)}), which compiles gems for Windows and Linux"
      end
    end

    # The llvm-mingw for +computer+, whose archive +runtimes+
    # (Fledge::Runtimes) has or downloads, unpacked into the cache. Raises
    # Fledge::Error when it can't be had, or can't run.
    def self.fetch(computer, runtimes:, log: nil, pins: PINS)
      pin = Pin.of(computer, pins)
      folder = File.join(runtimes.cache, "tools", pin.sha256, "unpacked-#{Digest::SHA256.hexdigest(LEFT_PACKED.join("\n"))[0, 8]}")
      KeptFolder.at(folder, make: "unpack llvm-mingw", log:) { |partial| unpack(pin, partial, runtimes, log) }
      new(folder, version: pin.version, computer:).tap(&:check)
    end

    # Unpacks the archive +pin+ gives into +folder+, and returns the folder
    # at its top.
    private_class_method def self.unpack(pin, folder, runtimes, log)
      archive = runtimes.tool(pin.url, sha256: pin.sha256, note: pin.note)
      log&.puts "Unpacking #{File.basename(archive)} into #{File.dirname(folder)}, once for every later build"
      Archive.unpack(archive, into: folder, except: LEFT_PACKED)
      top = Dir.children(folder).first or raise Error, "#{archive} holds nothing"
      File.join(folder, top)
    end

    # The release of llvm-mingw, which is named for its day.
    attr_reader :version

    # The folder it is unpacked in.
    attr_reader :folder

    def initialize(folder, version:, computer:)
      @folder = folder
      @version = version
      @computer = computer
    end

    # The path of its program +name+, such as <tt>clang</tt>.
    def program(name)
      File.join(@folder, "bin", @computer.executable(name))
    end

    # Runs its compiler, to see that it runs. Raises Fledge::Error when it
    # doesn't, as on a Linux without the zstd library it loads.
    def check
      Command.run(program("clang"), "--version", install: "It is llvm-mingw's, unpacked in #{@folder}.")
    end
  end
end
