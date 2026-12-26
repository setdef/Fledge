# frozen_string_literal: true

require "shellwords"
require_relative "cross_tools"

module Fledge
  class NativeBuild
    # The tools of a gem's build for Windows on another computer
    # (CrossTools), under MSYS2's names.
    class WindowsTools < CrossTools # :nodoc:
      # The tools beside the compilers, each of which llvm-mingw has after
      # the triple.
      TOOLS = %w[ar ranlib windres strip nm objdump objcopy dlltool].freeze

      # CMake's names for the processors.
      PROCESSORS = { "x64-mingw-ucrt" => "AMD64", "aarch64-mingw-ucrt" => "ARM64" }.freeze

      # What the linker calls each processor's format.
      FORMATS = { "x86_64" => "i386pep", "aarch64" => "arm64pe" }.freeze

      # An option that rbconfig.rb records for GCC's linker, which lld lacks
      # and which does nothing to a Windows program.
      UNWANTED = "-Wl,--no-as-needed"

      # The variables a build runs with, given the folder of the target's Ruby,
      # +ruby+, and its +path+ (PATH).
      #
      # bindgen reads headers with the developer's libclang, which stops at
      # the headers of x64's vector instructions that come with another
      # version of Clang, as llvm-mingw's do. Ruby's functions take none of
      # their types, so two guards have those headers passed over.
      def environment(ruby, path)
        write_tools(File.join(ruby, "bin"), path)
        sysroot = File.join(llvm_mingw.folder, triple)
        cmake = write_toolchain(system: { "CMAKE_SYSTEM_NAME" => "Windows", "CMAKE_SYSTEM_PROCESSOR" => PROCESSORS.fetch(@platform.name) },
          compilers: { "C" => "cc", "CXX" => "c++", "RC" => "windres" }, roots: [ruby, sysroot])
        variables(path, cmake:, bindgen: "--target=#{triple} --sysroot=#{sysroot.shellescape} -D__IMMINTRIN_H -D__X86INTRIN_H")
      end

      # A link takes the DLLs that the app contains, in +dlls+, before
      # llvm-mingw's static libraries.
      private def write_tools(dlls, path)
        write do |tools|
          paths = @computer.windows? ? [] : same_paths # : Array[String]
          COMPILERS.each { |name, names| tools.compiler(names, program(name) + paths, libraries: dlls, unwanted: UNWANTED) }
          TOOLS.each { |name| tools.tool([name, "llvm-#{name}"], program(name)) }
          LINKING.each { |name| tools.linking_tool(name, program(name)) }
        end
        cmake = which("cmake", path)
        ToolScripts.new(folder, triple:).script(["cmake"], cmake_driver(cmake)) if cmake && !@computer.windows?
      end

      # The command that starts llvm-mingw's +name+ for the platform. It has
      # each after the triple, but two of those are shell scripts, which
      # Windows doesn't start.
      private def program(name)
        return [llvm_mingw.program("#{triple}-#{name}")] unless @computer.windows? && %w[ld objdump].include?(name)

        (name == "ld") ? [llvm_mingw.program("ld.lld"), "-m", FORMATS.fetch(@platform.cpu)] : [llvm_mingw.program("llvm-objdump")]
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
    end
  end
end
