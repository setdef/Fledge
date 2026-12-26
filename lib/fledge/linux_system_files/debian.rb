# frozen_string_literal: true

require "stringio"
require "tmpdir"
require_relative "../archive"
require_relative "../command"

module Fledge
  class LinuxSystemFiles
    # The packages of Debian's that a gem for a Linux with glibc compiles
    # against, and what of them is written (Unpacking), laid out as the
    # system's top.
    #
    # Of static libraries and object files, which a link would put into an
    # app, only those in STATIC are, whose licenses let any app hold them
    # (ADR 111). glibc's <tt>libm.a</tt> and GCC's <tt>libquadmath.a</tt>,
    # among others, are under the LGPL with no exception for linking.
    class Debian # :nodoc:
      # What of a package has its files.
      DATA = "data.tar.xz"

      # What a link may put into an extension, from glibc and from GCC.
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
        libc_nonshared.a
        libgcc.a
        libgcc_eh.a
        libstdc++.a
        libstdc++fs.a
        libsupc++.a
        Scrt1.o
      ].freeze

      # ARM64's start files, which are under the LGPL with no exception for
      # linking before glibc 2.37, and whose place START takes.
      ARM64_START = %r{\Ausr/lib/aarch64-linux-gnu/S?crt1\.o\z}

      # The start code of a program for ARM64, whose own comment says why it
      # isn't glibc's.
      START = File.join(File.dirname(__FILE__), "start.c")

      # Where ARM64's libgcc is, of a newer GCC than its C++ library, and the
      # folder of that library's GCC, in which Clang looks for both.
      LIBGCC = "usr/lib/gcc/aarch64-linux-gnu/10/"
      GCC = "usr/lib/gcc/aarch64-linux-gnu/8/"

      # The folders of headers and libraries. Clang has headers of its own in
      # place of GCC's.
      FOLDERS = %r{\A(?:usr/include|(?:usr/)?lib)/}
      GCC_HEADERS = %r{\Ausr/lib/gcc/.*/include(?:-fixed)?/}

      # glibc's <tt>libm.so</tt> for x86-64 is a text that has the linker read
      # a static library under the LGPL beside the shared one, for functions
      # that only GCC's vectorizer calls. ARM64's is a link, as it is here.
      LIBM = %r{\Ausr/(lib/[^/]+)/libm\.so\z}

      # The files for the platform that GCC calls +triple+, with programs of
      # +llvm_mingw+'s (Fledge::LlvmMingw) to unpack them.
      def initialize(triple, llvm_mingw)
        @triple = triple
        @llvm_mingw = llvm_mingw
      end

      # What a person is told of whose files they are.
      def name
        "Debian's files"
      end

      # Yields the tar of each of +archives+ (an IO), and the name of the
      # package, an +ar+ archive that holds it.
      def each_tar(archives)
        Dir.mktmpdir("fledge-system") do |work|
          archives.each do |path|
            Command.run(@llvm_mingw.program("llvm-ar"), "x", "--output", work, path, DATA, install: "It is llvm-mingw's.")
            yield StringIO.new(Archive.unxz(File.join(work, DATA))), File.basename(path)
          end
        end
      end

      # Where the file at +path+ in a package is written, or +nil+ for one that
      # isn't.
      def place(path)
        return if !path.match?(FOLDERS) || path.match?(GCC_HEADERS) || path.match?(ARM64_START)

        path.sub(LIBGCC, GCC) if !path.end_with?(".a", ".o") || STATIC.include?(File.basename(path))
      end

      # The path that the file at +path+ is written as a link to, or +nil+.
      def link(path)
        library = path[LIBM, 1]
        "/#{library}/libm.so.6" if library
      end

      # Writes what no package has into +folder+: ARM64's start files, for a
      # program that may be loaded anywhere and for one that isn't.
      def finish(folder)
        return unless @triple == "aarch64-linux-gnu"

        %w[Scrt1.o crt1.o].each do |name|
          Command.run(@llvm_mingw.program("clang"), "--target=#{@triple}", "-O2", "-fPIC", "-fno-stack-protector", "-c", START,
            "-o", File.join(folder, "usr", "lib", @triple, name), install: "It is llvm-mingw's.")
        end
      end

      # The folder in +folder+ that has the system's headers and libraries.
      def root(folder)
        folder
      end

      # The options by which Clang finds GCC's files in +folder+: none, since
      # it looks below the system's top.
      def options(_folder)
        [] # : Array[String]
      end
    end
  end
end
