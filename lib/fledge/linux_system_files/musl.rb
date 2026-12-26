# frozen_string_literal: true

require "zlib"
require_relative "../command"
require_relative "../native_build/gcc_runtime"

module Fledge
  class LinuxSystemFiles
    # What a gem for a Linux with musl compiles against, and what of it is
    # written (Unpacking): musl, the kernel's headers, and GCC's libraries, of
    # a GCC toolchain (bazel-contrib/musl-toolchain), and none of its programs.
    #
    # Of GCC's libraries only the static ones are, and no shared one, since a
    # Linux with musl need not have them (NativeBuild::GccRuntime): a link
    # that finds no shared library takes the static one, whichever tool runs
    # it. Those in STATIC have licenses that let any app hold them (ADR 111).
    # GCC's <tt>libquadmath.a</tt> is under the LGPL.
    class Musl # :nodoc:
      # What a link may put into an extension: from musl, whose
      # <tt>libm.a</tt> and the like are empty, and from GCC.
      STATIC = %w[
        crt1.o
        crtbegin.o
        crtbeginS.o
        crtbeginT.o
        crtend.o
        crtendS.o
        crtfastmath.o
        crti.o
        crtn.o
        libatomic.a
        libc.a
        libcrypt.a
        libdl.a
        libgcc.a
        libgcc_eh.a
        libm.a
        libpthread.a
        libresolv.a
        librt.a
        libstdc++.a
        libstdc++fs.a
        libsupc++.a
        libutil.a
        libxnet.a
        Scrt1.o
      ].freeze

      # The files for the platform that GCC calls +triple+, with a program of
      # +llvm_mingw+'s (Fledge::LlvmMingw) to rid them of what no link keeps.
      def initialize(triple, llvm_mingw)
        @triple = triple
        @llvm_mingw = llvm_mingw
      end

      # What a person is told of whose files they are.
      def name
        "musl and GCC's libraries"
      end

      # Yields the tar of each of +archives+ (an IO), and its name.
      def each_tar(archives)
        archives.each { |path| Zlib::GzipReader.open(path) { |tar| yield tar, File.basename(path) } }
      end

      # Where the file at +path+ in the toolchain is written, or +nil+ for one
      # that isn't.
      def place(path)
        return path if path.start_with?("#{@triple}/include/") || path == "#{@triple}/lib/libc.so"

        path if path.match?(%r{\A(?:#{@triple}/lib|lib/gcc/#{@triple}/[^/]+)/[^/]+\z}) && STATIC.include?(File.basename(path))
      end

      # The path that the file at +path+ is written as a link to: none is.
      def link(_path)
        nil
      end

      # Takes the debugging information out of the libraries, which GCC
      # compressed with zlib and llvm-mingw's linker for Windows, which has no
      # zlib, can't read. Then writes what the linker reads in place of the
      # shared unwinder, which rustc and Clang ask for by name.
      def finish(folder)
        libraries = Dir.glob(File.join(folder, "**", "*.a"))
        Command.run(@llvm_mingw.program("llvm-strip"), "--strip-debug", *libraries, install: "It is llvm-mingw's.")
        File.write(File.join(folder, @triple, "lib", "libgcc_s.a"), NativeBuild::GccRuntime::UNWINDER)
      end

      # The folder in +folder+ that has the system's headers and libraries.
      def root(folder)
        File.join(folder, @triple)
      end

      # The options by which Clang finds GCC's files in +folder+.
      def options(folder)
        ["--gcc-toolchain=#{folder}"]
      end
    end
  end
end
