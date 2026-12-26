# frozen_string_literal: true

require "digest"
require "yaml"
require_relative "kept_folder"
require_relative "linux_system_files/debian"
require_relative "linux_system_files/musl"
require_relative "linux_system_files/unpacking"

module Fledge
  # The system's files that a gem's extension for Linux is compiled and
  # linked against on another computer: the C library's headers and link
  # files, the kernel's headers, and GCC's start files, +libgcc+, and C++
  # library. They come from their publishers' archives, pinned in PINS, which
  # any computer unpacks to the same files: a Debian or a Musl knows how each
  # is laid out. As llvm-mingw is (Fledge::LlvmMingw), they are unpacked once,
  # in the cache, and kept.
  class LinuxSystemFiles # :nodoc:
    # The file that pins them for each platform.
    PINS = File.join(File.dirname(__FILE__), "linux_system_files.yml")

    # What a change to what is written of the archives raises, so that a later
    # Fledge unpacks again what an earlier one unpacked by other rules.
    FORMAT = 2

    # One archive of a platform's, from PINS: its +url+, its +sha256+, and its
    # +size+ in bytes.
    class Pin < Data.define(:url, :sha256, :size)
      # Every Pin in the file +pins+ for +platform+.
      def self.of(platform, pins)
        all = YAML.safe_load_file(pins)
        files = platform.musl? ? [all.fetch("musl-for-gems").fetch("targets").fetch(platform.name)] : all.fetch("debian-for-gems").fetch(platform.name)
        files.map { |file| new(url: file.fetch("url"), sha256: file.fetch("sha256"), size: file.fetch("size")) }
      end
    end

    # The files for +platform+, which GCC calls +triple+, whose archives
    # +runtimes+ (Fledge::Runtimes) has or downloads, unpacked into the cache
    # with programs of +llvm_mingw+'s (Fledge::LlvmMingw). Raises
    # Fledge::Error when they can't be had.
    def self.fetch(platform, triple:, llvm_mingw:, runtimes:, log: nil, pins: PINS)
      source = platform.musl? ? Musl.new(triple, llvm_mingw) : Debian.new(triple, llvm_mingw)
      files = Pin.of(platform, pins)
      digest = Digest::SHA256.hexdigest([FORMAT, *files.map(&:sha256)].join("\n"))
      folder = File.join(runtimes.cache, "tools", digest, "unpacked")
      KeptFolder.at(folder, make: "unpack the system files of #{platform}", log:) do |partial|
        unpack(archives(files, platform, source, runtimes), partial, source)
        partial
      end
      new(folder, source)
    end

    # The path of each archive of +files+.
    private_class_method def self.archives(files, platform, source, runtimes)
      total = megabytes(files.sum(&:size))
      runtimes.tools(files.map do |file|
        size = (files.size == 1) ? "#{total} of" : "#{megabytes(file.size)} of the #{total} of"
        { url: file.url, sha256: file.sha256, note: "#{size} #{source.name} that gems for #{platform} compile against" }
      end)
    end

    private_class_method def self.megabytes(bytes)
      format("%.1f MB", bytes / 1_000_000.0)
    end

    private_class_method def self.unpack(archives, folder, source)
      unpacking = Unpacking.new(folder, source)
      source.each_tar(archives) { |tar, name| unpacking.add(tar, name) }
      unpacking.finish
      source.finish(folder)
    end

    def initialize(folder, source)
      @folder = folder
      @source = source
    end

    # The folder that has the system's headers and libraries, as the system's
    # top does.
    def root
      @source.root(@folder)
    end

    # The options by which Clang finds them, and GCC's files.
    def options
      ["--sysroot=#{root}", *@source.options(@folder)]
    end
  end
end
