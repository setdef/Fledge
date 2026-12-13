# frozen_string_literal: true

require "fileutils"

module Fledge
  class NativeBuild
    # GCC's C++ runtime, linked into what a gem's build on x64 Windows
    # compiles. MSYS2's g++ links a C++ extension against
    # <tt>libstdc++-6.dll</tt>, which neither Windows nor a runtime has,
    # unless the linker finds the library's static form first.
    #
    # mkmf has the linker search the <tt>lib</tt> folder of the Ruby it
    # runs on before the compiler's own, and a build runs on a copy of the
    # runtime that no app is made from (NativeBuild::RuntimeRuby). So this
    # puts the static libraries there, from the MSYS2 whose compiler the
    # build runs, since a static libstdc++ has to match the headers the gem
    # is compiled with. The app gets none of them.
    #
    # ARM64 Windows needs none: its runtimes hold LLVM's C++ runtime, which
    # MSYS2's clang++ links against there.
    #
    # This file is part of NativeBuild::SCRIPT, which the runtime's Ruby
    # runs.
    module GccRuntime
      # The static libraries of each platform whose compiler is GCC, in
      # its MSYS2 environment's <tt>lib</tt> folder: the C++ standard
      # library, and the threads library it needs, under both of its
      # names. Ruby's <tt>rbconfig.rb</tt> has GCC link libgcc statically
      # already.
      LIBRARIES = { "x64-mingw-ucrt" => %w[libstdc++.a libwinpthread.a libpthread.a] }.freeze

      # Copies LIBRARIES of +platform+, each that the MSYS2 at +msys2+ has,
      # into +lib+.
      def self.copy(msys2, platform:, lib:)
        from = File.join(msys2, Msys2::ENVIRONMENTS.fetch(platform).fetch(:folder), "lib")
        found = LIBRARIES.fetch(platform, []).map { |name| File.join(from, name) }.select { |path| File.file?(path) }
        FileUtils.cp(found, lib)
      end
    end
  end
end
