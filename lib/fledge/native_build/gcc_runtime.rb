# frozen_string_literal: true

require "fileutils"

module Fledge
  class NativeBuild
    # GCC's runtime libraries, linked into what a gem's build on x64 Windows
    # or musl Linux compiles. MSYS2's g++ links a C++ extension against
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
    # musl Linux needs it for the same reason: a musl Linux need not have
    # GCC's <tt>libstdc++.so.6</tt>, which Alpine installs only with a
    # package of its own, so auditwheel's musllinux policy lets no wheel
    # assume it, and Fledge::Linkage refuses an extension that needs it.
    # The static library comes from the developer's compiler, which
    # <tt>-print-file-name</tt> finds.
    #
    # musl Linux need not have GCC's <tt>libgcc_s.so.1</tt> either, which
    # unwinds the stack for a Rust panic. rustc names it on every link of a
    # shared library, as <tt>-lgcc_s</tt>, which GCC's
    # <tt>-static-libgcc</tt> doesn't change, so the linker finds UNWINDER
    # under that name, which lists the static libraries. A build by cargo
    # or CMake may not search the Ruby's <tt>lib</tt>, so #library_path has
    # the compiler search it in every link.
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

      # What the linker reads in place of <tt>libgcc_s.so</tt>: a linker
      # script, which takes the libraries from the folder of the compiler
      # that links.
      UNWINDER = "GROUP ( -lgcc_eh -lgcc )\n"

      # Copies LIBRARIES of +platform+, each that the MSYS2 at +msys2+ has,
      # into +lib+.
      def self.copy(msys2, platform:, lib:)
        from = File.join(msys2, Msys2::ENVIRONMENTS.fetch(platform).fetch(:folder), "lib")
        found = LIBRARIES.fetch(platform, []).map { |name| File.join(from, name) }.select { |path| File.file?(path) }
        FileUtils.cp(found, lib)
      end

      # Copies the static libstdc++ that +compiler+, a command, links,
      # into +lib+, when it has one.
      def self.copy_compilers(compiler, lib:)
        path = static(compiler, "libstdc++.a")
        FileUtils.cp(path, lib) if path
      end

      # Writes UNWINDER into +lib+ as <tt>libgcc_s.a</tt>, when +compiler+,
      # a command, has the static libraries it lists.
      def self.write_unwinder(compiler, lib:)
        File.write(File.join(lib, "libgcc_s.a"), UNWINDER) if static(compiler, "libgcc_eh.a")
      end

      # The LIBRARY_PATH that has GCC search +lib+ before its own folders,
      # and that keeps the folders of +given+, the developer's. GCC reads
      # an empty one as the folder it runs in. Alpine's GCC puts a folder
      # of LIBRARY_PATH before its own only when <tt>../lib</tt> leads
      # there from that folder (<tt>gcc -print-multi-os-directory</tt>), so
      # +lib+ has to be a folder named +lib+, as the runtime's is.
      def self.library_path(lib, given)
        [lib, *given.to_s.split(File::PATH_SEPARATOR)].reject(&:empty?).join(File::PATH_SEPARATOR)
      end

      # The path of +compiler+'s static library +name+, or +nil+: GCC
      # prints the name alone for a file it doesn't find.
      def self.static(compiler, name)
        path = IO.popen([*compiler, "-print-file-name=#{name}"], err: File::NULL, &:read).to_s.strip
        path if File.absolute_path?(path) && File.file?(path)
      rescue SystemCallError
        nil
      end
      private_class_method :static
    end
  end
end
