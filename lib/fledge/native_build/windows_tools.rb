# frozen_string_literal: true

require "fileutils"
require "shellwords"
require_relative "../llvm_mingw"

module Fledge
  class NativeBuild
    # The tools a gem's build finds for a Windows +platform+ on a computer
    # of another one: llvm-mingw's, under the names that a build on Windows
    # finds MSYS2's by, in a folder of the build's that comes first on PATH.
    #
    # The compilers are WINDOWS_DRIVER, a script that starts llvm-mingw's
    # clang as a gem's build expects of the compiler it takes the place of.
    # The names are plain ones, such as +cc+ and +ar+, since the runtime's
    # <tt>rbconfig.rb</tt> records those, and the same after the target's
    # triple, by which a +configure+ script looks for a cross compiler's.
    # Plain +ld+ and +as+ stay this computer's: its own compiler, which a
    # build may run to make a program it then runs, finds those on PATH. So
    # LD and AS name the target's, for libtool among others, which takes a
    # linker it doesn't know for Microsoft's.
    class WindowsTools # :nodoc:
      # The script that each compiler is.
      WINDOWS_DRIVER = File.join(File.dirname(__FILE__), "windows_driver.sh")

      # What GCC and llvm-mingw call each platform.
      TRIPLES = { "x64-mingw-ucrt" => "x86_64-w64-mingw32", "aarch64-mingw-ucrt" => "aarch64-w64-mingw32" }.freeze

      # The names of the compilers, by llvm-mingw's.
      COMPILERS = { "clang" => %w[cc gcc clang], "clang++" => %w[c++ g++ clang++] }.freeze

      # The other tools, each of which llvm-mingw has after the triple.
      TOOLS = %w[ar ranlib windres strip nm objdump objcopy dlltool].freeze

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
        folder = write_drivers(File.join(ruby, "bin"), path)
        own = which("cc", path)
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
      private def write_drivers(dlls, path)
        folder = File.join(@work, "tools")
        FileUtils.mkdir_p(folder)
        COMPILERS.each do |name, names|
          settings = { "COMPILER" => llvm_mingw.program("#{triple}-#{name}"), "TRIPLE" => triple, "DLLS" => dlls, "SEPARATOR" => File::PATH_SEPARATOR }
          driver = settings.map { |key, value| "#{key}=#{value.shellescape}\n" }.join + File.read(WINDOWS_DRIVER)
          names.each { |each| script(folder, [each, "#{triple}-#{each}"], driver) }
        end
        TOOLS.each { |name| script(folder, [name, "#{triple}-#{name}"], start(name)) }
        LINKING.each { |name| script(folder, ["#{triple}-#{name}"], start(name)) }
        %w[ar ranlib].each { |name| FileUtils.cp(File.join(folder, name), File.join(folder, "llvm-#{name}")) }
        cmake = which("cmake", path)
        script(folder, ["cmake"], cmake_driver(cmake)) if cmake
        folder
      end

      # Writes +text+ as a program of +folder+ under each of +names+.
      private def script(folder, names, text)
        paths = names.map { |name| File.join(folder, name) }
        paths.each { |path| File.write(path, "#!/bin/sh\n#{text}") }
        FileUtils.chmod(0o755, paths)
      end

      # What starts llvm-mingw's tool +name+ for the platform.
      private def start(name)
        "exec #{llvm_mingw.program("#{triple}-#{name}").shellescape} \"$@\"\n"
      end

      # CMake with the Makefiles of this computer's +make+ in place of the
      # ones a gem asks for on Windows, where MSYS2's +make+ runs.
      private def cmake_driver(cmake)
        <<~SH
          for word; do
            shift
            [ "$word" = "MSYS Makefiles" ] && word="Unix Makefiles"
            set -- "$@" "$word"
          done
          exec #{cmake.shellescape} "$@"
        SH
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

      # The program +name+ on +path+, by its full path, or +nil+.
      private def which(name, path)
        path.split(File::PATH_SEPARATOR).map { |folder| File.join(folder, @computer.executable(name)) }.find { |file| File.file?(file) && File.executable?(file) }
      end
    end
  end
end
