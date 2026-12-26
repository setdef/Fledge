# frozen_string_literal: true

require "digest"
require "stringio"
require "tmpdir"
require "yaml"
require_relative "archive"
require_relative "command"
require_relative "kept_folder"
require_relative "linux_system_files/unpacking"

module Fledge
  # The system's files that a gem's extension for Linux is compiled and
  # linked against on another computer: the C library's headers and link
  # files, the kernel's headers, and GCC's start files, +libgcc+, and C++
  # library. They are Debian 10's packages, pinned in PINS, which any computer
  # unpacks to the same files.
  #
  # This is the one class that knows where they come from and how they are
  # laid out. As llvm-mingw is (Fledge::LlvmMingw), they are unpacked once, in
  # the cache, and kept.
  class LinuxSystemFiles # :nodoc:
    # The file that pins them for each platform.
    PINS = File.join(File.dirname(__FILE__), "linux_system_files.yml")

    # What a change to Unpacking or START raises, so that a later Fledge
    # unpacks again what an earlier one unpacked by other rules.
    FORMAT = 1

    # What of a package of Debian's has its files.
    DATA = "data.tar.xz"

    # The start code of a program for ARM64, whose own comment says why it
    # isn't glibc's.
    START = File.join(File.dirname(__FILE__), "linux_system_files", "start.c")

    # One archive of a platform's, from PINS: its +url+, its +sha256+, and its
    # +size+ in bytes.
    class Pin < Data.define(:url, :sha256, :size)
      # Every Pin in the file +pins+ for +platform+.
      def self.of(platform, pins)
        YAML.safe_load_file(pins).fetch("debian-for-gems").fetch(platform.name)
          .map { |file| new(url: file.fetch("url"), sha256: file.fetch("sha256"), size: file.fetch("size")) }
      end
    end

    # The files for +platform+, whose archives +runtimes+ (Fledge::Runtimes)
    # has or downloads, unpacked into the cache with a program of
    # +llvm_mingw+'s (Fledge::LlvmMingw). Raises Fledge::Error when they
    # can't be had.
    def self.fetch(platform, llvm_mingw:, runtimes:, log: nil, pins: PINS)
      files = Pin.of(platform, pins)
      digest = Digest::SHA256.hexdigest([FORMAT, *files.map(&:sha256)].join("\n"))
      folder = File.join(runtimes.cache, "tools", digest, "unpacked")
      new(KeptFolder.at(folder, make: "unpack the system files of #{platform}", log:) do |partial|
        unpack(archives(files, platform, runtimes), partial, llvm_mingw)
        write_start(File.join(partial, "usr", "lib", "aarch64-linux-gnu"), llvm_mingw) if platform.cpu == "aarch64"
        partial
      end)
    end

    # The path of each archive of +files+.
    private_class_method def self.archives(files, platform, runtimes)
      total = megabytes(files.sum(&:size))
      runtimes.tools(files.map do |file|
        { url: file.url, sha256: file.sha256, note: "#{megabytes(file.size)} of the #{total} of Debian's files that gems for #{platform} compile against" }
      end)
    end

    private_class_method def self.megabytes(bytes)
      format("%.1f MB", bytes / 1_000_000.0)
    end

    # Unpacks +archives+ into +folder+. A package of Debian's
    # is an +ar+ archive, whose <tt>data.tar.xz</tt> has the files.
    private_class_method def self.unpack(archives, folder, llvm_mingw)
      unpacking = Unpacking.new(folder)
      Dir.mktmpdir("fledge-system") do |work|
        archives.each do |path|
          Command.run(llvm_mingw.program("llvm-ar"), "x", "--output", work, path, DATA, install: "It is llvm-mingw's.")
          unpacking.add(StringIO.new(Archive.unxz(File.join(work, DATA))), File.basename(path))
        end
      end
      unpacking.finish
    end

    # Compiles START into +folder+, for a program that may be loaded anywhere
    # and for one that isn't.
    private_class_method def self.write_start(folder, llvm_mingw)
      paths = %w[Scrt1.o crt1.o].map { |name| File.join(folder, name) }
      paths.each do |path|
        Command.run(llvm_mingw.program("clang"), "--target=aarch64-linux-gnu", "-O2", "-fPIC", "-fno-stack-protector", "-c", START, "-o", path,
          install: "It is llvm-mingw's.")
      end
    end

    # The folder they are unpacked in, which is laid out as the system's top.
    attr_reader :folder

    def initialize(folder)
      @folder = folder
    end
  end
end
