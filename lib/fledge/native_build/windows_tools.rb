# frozen_string_literal: true

require "fileutils"
require "shellwords"
require_relative "../llvm_mingw"
require_relative "windows_programs"
require_relative "windows_scripts"

module Fledge
  class NativeBuild
    # The tools a gem's build finds for a Windows +platform+ on a computer
    # of another one: llvm-mingw's, under the names that a build on Windows
    # finds MSYS2's by, in a folder of the build's that comes first on PATH.
    #
    # The compilers are drivers (WindowsScripts, WindowsPrograms), which start
    # llvm-mingw's clang as a gem's build expects of the compiler it takes the
    # place of. The names are plain ones, such as +cc+ and +ar+, since the runtime's
    # <tt>rbconfig.rb</tt> records those, and the same after the target's
    # triple, by which a +configure+ script looks for a cross compiler's.
    # Plain +ld+ and +as+ stay this computer's: its own compiler, which a
    # build may run to make a program it then runs, finds those on PATH. So
    # LD and AS name the target's, for libtool among others, which takes a
    # linker it doesn't know for Microsoft's.
    class WindowsTools # :nodoc:
      # What GCC and llvm-mingw call each platform.
      TRIPLES = { "x64-mingw-ucrt" => "x86_64-w64-mingw32", "aarch64-mingw-ucrt" => "aarch64-w64-mingw32" }.freeze

      # The tools that have the name after the triple alone.
      LINKING = %w[ld as].freeze

      # CMake's names for the processors.
      PROCESSORS = { "x64-mingw-ucrt" => "AMD64", "aarch64-mingw-ucrt" => "ARM64" }.freeze

      # Rust's name for each platform whose libraries LLVM's tools link.
      RUST = { "x64-mingw-ucrt" => "x86_64-pc-windows-gnullvm", "aarch64-mingw-ucrt" => "aarch64-pc-windows-gnullvm" }.freeze

      # Rust's name for each computer, whose own compiler links what a build
      # makes to run, such as a crate's build script.
      HOSTS = {
        "arm64-darwin" => "aarch64-apple-darwin",
        "x86_64-linux" => "x86_64-unknown-linux-gnu",
        "aarch64-linux" => "aarch64-unknown-linux-gnu",
        "x86_64-linux-musl" => "x86_64-unknown-linux-musl",
        "aarch64-linux-musl" => "aarch64-unknown-linux-musl",
        "x64-mingw-ucrt" => "x86_64-pc-windows-gnu",
        "aarch64-mingw-ucrt" => "aarch64-pc-windows-gnullvm",
      }.freeze

      # The tools for +platform+ on +computer+, two Fledge::Platform values.
      # +runtimes+ (Fledge::Runtimes) has the llvm-mingw that the file +pins+
      # gives, or downloads it, +work+ is the build's folder, and +log+ is
      # where a download is told of.
      def initialize(platform:, computer:, runtimes:, work:, log:, pins: LlvmMingw::PINS)
        @platform = platform
        @computer = computer
        @runtimes = runtimes
        @work = work
        @log = log
        @pins = pins
      end

      # What compiles, for a person: llvm-mingw, with its release.
      def name
        "llvm-mingw #{llvm_mingw.version}"
      end

      # The variables a build runs with, given its +path+ (PATH) and the
      # folder of the target's Ruby, +ruby+: the tools first on PATH, CMake's
      # toolchain file, and this computer's C compiler, when it has one, for
      # a build that makes a program to run, Cargo's among them.
      def environment(ruby, path)
        folder = write_tools(File.join(ruby, "bin"), path)
        own = compiler_to_run(path)
        {
          "PATH" => [folder, path].join(File::PATH_SEPARATOR),
          "CMAKE_TOOLCHAIN_FILE" => write_cmake(folder, ruby),
          **LINKING.to_h { |name| [name.upcase, "#{triple}-#{name}"] },
          **rust,
          **(own ? { "CC_FOR_BUILD" => own, "HOST_CC" => own, "CARGO_TARGET_#{HOSTS.fetch(@computer.name).tr('-', '_').upcase}_LINKER" => own } : {}),
        }
      end

      # What aims Cargo at the platform, and bindgen, which reads C headers,
      # at llvm-mingw's. bindgen reads them with the developer's libclang,
      # which stops at the headers of x64's vector instructions that come with
      # another version of Clang, as llvm-mingw's do. Ruby's functions take
      # none of their types, so two guards have those headers passed over.
      private def rust
        target = RUST.fetch(@platform.name)
        sysroot = File.join(llvm_mingw.folder, triple)
        { "CARGO_BUILD_TARGET" => target, "BINDGEN_EXTRA_CLANG_ARGS_#{target.tr('-', '_')}" => "--target=#{triple} --sysroot=#{sysroot.shellescape} -D__IMMINTRIN_H -D__X86INTRIN_H" }
      end

      private def llvm_mingw
        @llvm_mingw ||= LlvmMingw.fetch(@computer, runtimes: @runtimes, log: @log, pins: @pins)
      end

      private def triple
        TRIPLES.fetch(@platform.name)
      end

      # Writes the tools, and returns their folder. +dlls+ is the folder of
      # the DLLs an app contains.
      private def write_tools(dlls, path)
        folder = File.join(@work, "tools")
        FileUtils.mkdir_p(folder)
        (@computer.windows? ? WindowsPrograms : WindowsScripts).new(folder, llvm_mingw:, triple:).write(dlls:, cmake: which("cmake", path))
        folder
      end

      # Writes the file from which CMake learns that it builds for Windows,
      # which it reads when it configures a new build folder
      # (<tt>CMAKE_TOOLCHAIN_FILE</tt>, in CMake 3.21 and later), and returns
      # its path. CMake then looks for libraries and headers only among the
      # target's and what the build made.
      private def write_cmake(folder, ruby)
        compilers = { "C" => "cc", "CXX" => "c++", "RC" => "windres" }
        roots = [ruby, File.join(llvm_mingw.folder, triple), @work]
        path = File.join(@work, "windows.cmake")
        File.write(path, <<~CMAKE)
          set(CMAKE_SYSTEM_NAME Windows)
          set(CMAKE_SYSTEM_PROCESSOR #{PROCESSORS.fetch(@platform.name)})
          #{compilers.map { |language, name| "set(CMAKE_#{language}_COMPILER \"#{File.join(folder, name)}\")" }.join("\n")}
          set(CMAKE_FIND_ROOT_PATH #{roots.map { |root| "\"#{root}\"" }.join(' ')})
          set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
          set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
          set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
          set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
        CMAKE
        path
      end

      # The C compiler of programs that a build runs: this computer's, or on
      # Windows llvm-mingw's, which compiles for both processors.
      private def compiler_to_run(path)
        @computer.windows? ? llvm_mingw.program("#{TRIPLES.fetch(@computer.name)}-clang") : which("cc", path)
      end

      # The program +name+ on +path+, by its full path, or +nil+.
      private def which(name, path)
        path.split(File::PATH_SEPARATOR).map { |folder| File.join(folder, @computer.executable(name)) }.find { |file| File.file?(file) }
      end
    end
  end
end
