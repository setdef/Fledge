# frozen_string_literal: true

require "fileutils"
require_relative "../archive/tar_entries"
require_relative "../entry"
require_relative "../error"

module Fledge
  class LinuxSystemFiles
    # Writes what a compiler and a linker read of a system's archives into a
    # +folder+, the same files on every computer.
    #
    # A link becomes a copy of the file it leads to in the +folder+, since a
    # Windows account may not make links, and since some lead from the top of
    # the system. A link to a file that isn't there, such as to a library of a
    # package that Fledge doesn't take, is left out. So are two files whose
    # names differ only by case (headers of the kernel's packet filter): most
    # disks of macOS and Windows keep one of them, and a gem would be compiled
    # with the other's text, where the compiler now says that there is none.
    #
    # Of static libraries and object files, which a link would put into an
    # app, it writes only those in STATIC, whose licenses let any app hold them
    # (ADR 111). glibc's <tt>libm.a</tt> and GCC's <tt>libquadmath.a</tt>,
    # among others, are under the LGPL with no exception for linking.
    class Unpacking # :nodoc:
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

      def initialize(folder)
        @folder = folder
        @links = {} # : Hash[String, String]
        @written = {} # : Hash[String, String]
      end

      # Writes the files of the tar that +tar+ (an IO) gives, which a message
      # calls +name+, and notes its links.
      def add(tar, name)
        Archive::TarEntries.new(tar, name).each do |path, link, block|
          next unless wanted?(path)
          raise Error, "#{name} holds #{path}, which is not a safe path" unless Entry.safe_path?(path)

          path = path.sub(LIBGCC, GCC)
          case block.header.typeflag
          when "0" then file(path, block)
          when "2" then @links[path] = link.start_with?("/") ? link.delete_prefix("/") : File.join(File.dirname(path), link)
          end
        end
      end

      # Copies what each link leads to into its place.
      def finish
        @links.each_key do |path|
          found = follow(path)
          copy(found, path) if found
        end
      end

      private def wanted?(path)
        path.match?(FOLDERS) && !path.match?(GCC_HEADERS) && !path.match?(ARM64_START) && (!path.end_with?(".a", ".o") || STATIC.include?(File.basename(path)))
      end

      private def file(path, block)
        library = path[LIBM, 1]
        return @links[path] = "#{library}/libm.so.6" if library

        same = @written[path.downcase]
        return FileUtils.rm_f(File.join(@folder, same)) if same && same != path

        @written[path.downcase] = path
        to = File.join(@folder, path)
        FileUtils.mkdir_p(File.dirname(to))
        File.binwrite(to, block.read.to_s)
      end

      # The path of the file that the link at +path+ leads to, or +nil+.
      private def follow(path)
        seen = [] # : Array[String]
        while (link = @links[path])
          return if seen.include?(path)

          seen << path
          path = File.expand_path(link, "/").sub(%r{\A(?:[A-Za-z]:)?/}, "")
        end
        path if File.file?(File.join(@folder, path))
      end

      private def copy(from, to)
        to = File.join(@folder, to)
        FileUtils.mkdir_p(File.dirname(to))
        FileUtils.cp(File.join(@folder, from), to)
      end
    end
  end
end
