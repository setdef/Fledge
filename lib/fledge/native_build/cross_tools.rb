# frozen_string_literal: true

require "fileutils"
require_relative "../llvm_mingw"
require_relative "tool_programs"
require_relative "tool_scripts"

module Fledge
  class NativeBuild
    # The tools a gem's build finds for a +platform+ on a computer of another
    # one: llvm-mingw's, under the names that a build on the platform finds
    # its own by, in a folder of the build's that comes first on PATH. This
    # has what the tools of every system share. A subclass for each writes
    # them, and answers the variables a build runs with (#environment).
    #
    # The compilers are drivers (ToolScripts, and on Windows ToolPrograms),
    # which start llvm-mingw's clang as a gem's build expects of the compiler
    # it takes the place of. The names are plain ones, such as +cc+ and +ar+, since the runtime's
    # <tt>rbconfig.rb</tt> records those, and the same after the target's
    # triple, by which a +configure+ script looks for a cross compiler's.
    # Plain +ld+ and +as+ stay this computer's: its own compiler, which a
    # build may run to make a program it then runs, finds those on PATH. So
    # LD and AS name the target's, for libtool among others, which takes a
    # linker it doesn't know for Microsoft's.
    class CrossTools # :nodoc:
      # The names of the compilers, by llvm-mingw's.
      COMPILERS = { "clang" => %w[cc gcc clang], "clang++" => %w[c++ g++ clang++] }.freeze

      # The tools that have the name after the triple alone.
      LINKING = %w[ld as].freeze

      # What a compiled file has in place of the folder it was compiled in.
      PLACE = "/build"

      # What GCC calls each platform that gems are compiled for, which Clang
      # knows too.
      TRIPLES = {
        "x86_64-linux" => "x86_64-linux-gnu",
        "aarch64-linux" => "aarch64-linux-gnu",
        "x86_64-linux-musl" => "x86_64-linux-musl",
        "aarch64-linux-musl" => "aarch64-linux-musl",
        "x64-mingw-ucrt" => "x86_64-w64-mingw32",
        "aarch64-mingw-ucrt" => "aarch64-w64-mingw32",
      }.freeze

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

      # Rust's name for each platform that gems are compiled for: on Windows,
      # the one whose libraries LLVM's tools link.
      RUST = HOSTS.merge("x64-mingw-ucrt" => "x86_64-pc-windows-gnullvm").freeze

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

      private def triple
        TRIPLES.fetch(@platform.name)
      end

      # The folder that the tools are written into, which it makes.
      private def folder
        File.join(@work, "tools").tap { |path| FileUtils.mkdir_p(path) }
      end

      # The options that have Clang record PLACE where a path starts with the
      # build's folder, whose name differs each time. HiddenFolders writes over
      # such a path in the compiled file, but the linker sorts the texts of one
      # by their hashes before that. On Windows, a build may give a compiler
      # the folder with either separator.
      private def same_paths
        paths = [@work, File.realpath(@work)]
        paths += paths.map { |path| path.tr("/", "\\") } if @computer.windows?
        paths.uniq.map { |path| "-ffile-prefix-map=#{path}=#{PLACE}" }
      end

      # What writes the tools into #folder. The block says what each is, and
      # they are all there when it ends.
      private def write
        tools = @computer.windows? ? ToolPrograms.new(folder, triple:, llvm_mingw:) : ToolScripts.new(folder, triple:)
        yield tools
        tools.finish
      end

      # The variables a build runs with, given its +path+ (PATH), CMake's
      # toolchain file, +cmake+, and what bindgen has its libclang read the
      # platform's headers with, +bindgen+: the tools first on PATH, the
      # platform's triple, for what reads it from RbConfig (TargetRuby), and
      # this computer's C compiler, when it has one, for a build that makes a
      # program to run, Cargo's among them.
      private def variables(path, cmake:, bindgen:)
        own = compiler_to_run(path)
        rust = RUST.fetch(@platform.name)
        {
          "PATH" => [folder, path].join(File::PATH_SEPARATOR),
          "CMAKE_TOOLCHAIN_FILE" => cmake,
          "CONFIG_SITE" => write_site,
          "FLEDGE_TRIPLE" => triple,
          **LINKING.to_h { |name| [name.upcase, "#{triple}-#{name}"] },
          "CARGO_BUILD_TARGET" => rust,
          "BINDGEN_EXTRA_CLANG_ARGS_#{rust.tr('-', '_')}" => bindgen,
          **(own ? { "CC_FOR_BUILD" => own, "HOST_CC" => own, "CARGO_TARGET_#{HOSTS.fetch(@computer.name).tr('-', '_').upcase}_LINKER" => own } : {}),
        }
      end

      private def llvm_mingw
        @llvm_mingw ||= LlvmMingw.fetch(@computer, runtimes: @runtimes, log: @log, pins: @pins)
      end

      # Writes the file that every configure script of autoconf's reads as it
      # starts (<tt>CONFIG_SITE</tt>), and returns its path. It gives the
      # platform to a script that was started with no <tt>--host</tt>, as
      # RubyGems starts one, which would otherwise try to run what it compiled.
      private def write_site
        path = File.join(@work, "config.site")
        File.write(path, <<~SH)
          if test -z "$host_alias"; then
            host_alias=#{triple}
            ac_tool_prefix=#{triple}-
            cross_compiling=yes
          fi
        SH
        path
      end

      # Writes the file from which CMake learns that it builds for the
      # platform, which it reads when it configures a new build folder
      # (<tt>CMAKE_TOOLCHAIN_FILE</tt>, in CMake 3.21 and later), and returns
      # its path. It sets +system+, and the compiler of each language in
      # +compilers+ from the tools. CMake then looks for libraries and headers
      # only in +roots+ and in what the build made.
      private def write_toolchain(system:, compilers:, roots:)
        path = File.join(@work, "toolchain.cmake")
        File.write(path, <<~CMAKE)
          #{system.map { |name, value| "set(#{name} #{value})" }.join("\n")}
          #{compilers.map { |language, name| "set(CMAKE_#{language}_COMPILER \"#{File.join(folder, @computer.executable(name))}\")" }.join("\n")}
          set(CMAKE_FIND_ROOT_PATH #{[*roots, @work].map { |root| "\"#{root}\"" }.join(' ')})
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
