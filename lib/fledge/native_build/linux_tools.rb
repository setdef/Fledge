# frozen_string_literal: true

require "shellwords"
require_relative "../linux_system_files"
require_relative "cross_tools"

module Fledge
  class NativeBuild
    # The tools of a gem's build for Linux on another computer (CrossTools),
    # under GCC's names: llvm-mingw's clang and its linker, given the system's
    # files for the platform (Fledge::LinuxSystemFiles), so that a compiled
    # file needs what one compiled by GCC on such a Linux needs.
    class LinuxTools < CrossTools # :nodoc:
      # What the linker calls each processor's format.
      FORMATS = { "x86_64" => "elf_x86_64", "aarch64" => "aarch64linux" }.freeze

      # The tools beside the compilers, by LLVM's names. rbconfig.rb has the
      # names of the first three after GCC's.
      TOOLS = %w[ar nm ranlib strip objdump objcopy readelf].freeze

      # GCC's libraries and LLVM's linker, in place of the libraries that
      # llvm-mingw's clang links for Windows.
      GCC = %w[-fuse-ld=lld -rtlib=libgcc -unwindlib=libgcc -stdlib=libstdc++].freeze

      # What a link for each platform needs beside them. ARM64's default
      # runtime needs a newer glibc than the system's files have, so its libruby
      # asks for functions that a link doesn't find there.
      OPTIONS = { "aarch64-linux" => %w[-Wl,--allow-shlib-undefined] }.freeze

      # An option that rbconfig.rb records for the linker, for debugging
      # information, which a link leaves out. llvm-mingw's linker for Windows
      # refuses it, having no zlib.
      UNWANTED = "-Wl,--compress-debug-sections=zlib"

      def initialize(files: LinuxSystemFiles::PINS, **)
        super(**)
        @files = files
      end

      # The variables a build runs with, given the folder of the target's Ruby,
      # +ruby+, and its +path+ (PATH).
      #
      # Rust links musl statically unless it is told not to, and then makes no
      # shared library. A program that Cargo starts in rustc's place tells it,
      # since a gem's Makefile may export RUSTFLAGS, for which Cargo passes over
      # the flags it has for the target. Cargo compiles a build script, which
      # runs here, without naming a target.
      def environment(ruby, path)
        rustc = nil # : String?
        write do |tools|
          write_tools(tools, (@platform.musl? || @computer.windows?) ? File.join(ruby, "lib") : "")
          rustc = tools.rustc("fledge-rustc", target: RUST.fetch(@platform.name), options: %w[-C target-feature=-crt-static]) if @platform.musl?
        end
        # CMake's own default for Linux, which CMake on Windows would take to
        # be a folder of programs there, with spaces in its name.
        prefix = "/usr/local CACHE PATH \"\""
        cmake = write_toolchain(system: { "CMAKE_SYSTEM_NAME" => "Linux", "CMAKE_SYSTEM_PROCESSOR" => @platform.cpu, "CMAKE_INSTALL_PREFIX" => prefix },
          compilers: { "C" => "cc", "CXX" => "c++" }, roots: [ruby, system_files.root])
        found = variables(path, cmake:, bindgen: "--target=#{triple} --sysroot=#{system_files.root.shellescape}")
        # CMake on Windows writes Visual Studio's projects unless it is told of
        # MSYS2's make, which runs a gem's other Makefiles.
        found = found.merge("CMAKE_GENERATOR" => "MSYS Makefiles") if @computer.windows?
        rustc ? found.merge("RUSTC_WRAPPER" => rustc) : found
      end

      private def system_files
        @system_files ||= LinuxSystemFiles.fetch(@platform, triple:, llvm_mingw:, runtimes: @runtimes, log: @log, pins: @files)
      end

      # A link searches +libraries+, the runtime's, last, when it is given them:
      # for musl, as a build on musl has it do (NativeBuild::GccRuntime), and on
      # Windows, since a Makefile that mkmf writes there for Linux has that
      # folder without its drive.
      private def write_tools(tools, libraries)
        COMPILERS.each { |name, names| tools.compiler(names, compiler(name), libraries:, unwanted: UNWANTED) }
        TOOLS.each { |name| tools.tool([name, "llvm-#{name}", "gcc-#{name}"], [llvm_mingw.program("llvm-#{name}")]) }
        tools.linking_tool("ld", [llvm_mingw.program("ld.lld"), "-m", FORMATS.fetch(@platform.cpu), "--sysroot=#{system_files.root}"])
        tools.linking_tool("as", [*compiler("clang"), "-Wno-unused-command-line-argument", "-c", "-x", "assembler"])
      end

      # The command that starts llvm-mingw's +name+, clang or clang++, for the
      # platform.
      private def compiler(name)
        [llvm_mingw.program(name), "--target=#{triple}", *system_files.options, *GCC, *OPTIONS.fetch(@platform.name, []), *same_paths]
      end
    end
  end
end
