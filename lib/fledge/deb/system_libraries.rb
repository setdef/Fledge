# frozen_string_literal: true

require "fileutils"
require_relative "../binary"
require_relative "../command"

module Fledge
  module Deb
    # The libraries an app's gems load from the Linux distribution, which
    # fledge.kdl lists (Config::Linux), and the packages that provide them,
    # which dpkg-shlibdeps finds on a computer that has it.
    class SystemLibraries # :nodoc:
      # What to do when this computer has no dpkg-shlibdeps.
      SHLIBDEPS = "Install dpkg-dev, which has it, such as with sudo apt install dpkg-dev (build-essential brings it)."

      # glibc's own libraries, which the package's dependency on glibc covers.
      GLIBC = /\A(?:lib(?:c|m|dl|pthread|rt|resolv|util|anl|nsl)\.so\.\d+|ld-linux.*)\z/

      # +listed+ are the sonames fledge.kdl lists, and +cpu+ the app's
      # processor, in the app's folder +folder+, installed as +package+.
      def initialize(folder:, package:, cpu:, listed:)
        @folder = folder
        @package = package
        @cpu = cpu
        @listed = listed
      end

      # The packages that provide the libraries, as dpkg-shlibdeps finds
      # them for the compiled files that need one (#needing): each with the
      # oldest version whose symbols the files use, from the package's own
      # symbols or shlibs file (Debian Policy 8.6), and any other package
      # those files need, but not glibc's, which +Depends+ names already.
      # None when no file needs a listed library, and then no file is read
      # when +listed+ is empty. +work+ is a folder to lay the package out in.
      # Raises Fledge::Error when dpkg-shlibdeps is missing or fails.
      def packages(work)
        return [] if needing.empty?

        root = lay_out(work)
        inside = -> (path) { File.join(root, "usr", "lib", @package, path.delete_prefix("#{@folder}/")) }
        folders = binaries.keys.map { |path| "-l#{File.dirname(inside.call(path))}" }.uniq
        files = needing.keys.map { |path| "-e#{inside.call(path)}" }
        output = Command.read("dpkg-shlibdeps", "-O", "-xlibc6", *folders, *files, chdir: work, install: SHLIBDEPS)
        output[/^shlibs:Depends=(.*)$/, 1].to_s.split(",").map(&:strip).reject(&:empty?)
      end

      # The libraries whose packages #packages works out: those the files of
      # #needing need, but glibc's and those the app ships.
      def unresolved
        shipped = binaries.values.filter_map(&:soname) + binaries.keys.map { |path| File.basename(path) }
        (needing.values.flat_map(&:needed).uniq - shipped).grep_v(GLIBC).sort
      end

      # The compiled files for the app's processor that need a listed
      # library. A file for another processor (Binary#for?), which a gem for
      # every platform carries beside its own, never loads in the app, so it
      # asks nothing of the system; dpkg-shlibdeps would look for that
      # processor's packages of the libraries.
      private def needing
        @needing ||= @listed.empty? ? {} : binaries.select { |_, binary| binary.needed.intersect?(@listed) }
      end

      private def binaries
        @binaries ||= Binary.read(Dir.glob("**/*", base: @folder).map { |path| File.join(@folder, path) }.select { |path| elf?(path) })
          .select { |_, binary| binary.for?(@cpu) }
      end

      # Whether the file at +path+ is an ELF file, which alone Linux loads:
      # a gem for every platform carries its Mach-O and PE files too, and
      # this computer may have nothing that reads a Mach-O file.
      private def elf?(path)
        File.file?(path) && !File.symlink?(path) && Binary.format_of(File.binread(path, 8).to_s) == :elf
      end

      # The app under +work+ as a package holds it, which dpkg-shlibdeps
      # tells by its DEBIAN folder, with an empty debian/control, which it
      # reads in the folder it runs in, and a debian/shlibs.local for the
      # libraries the app ships (#shipped).
      private def lay_out(work)
        root = File.join(work, "root")
        app = File.join(root, "usr", "lib", @package)
        FileUtils.mkdir_p([File.join(root, "DEBIAN"), File.dirname(app), File.join(work, "debian")])
        FileUtils.cp_r(@folder, app, preserve: true)
        File.write(File.join(work, "debian", "control"), "")
        File.write(File.join(work, "debian", "shlibs.local"), shipped)
        root
      end

      # The lines of a <tt>debian/shlibs.local</tt> (deb-shlibs(5)) that
      # give each library of the app's that has a SONAME, other than the
      # listed ones, an empty list of dependencies. No package provides such
      # a library, so dpkg-shlibdeps would stop for want of its dependency
      # information wherever a file's RUNPATH led it to a copy outside the
      # package, such as the folder where the build unpacked the runtime; it
      # reads this file first. deb-shlibs(5) splits a name into the library
      # and its version as <tt>NAME.so.VERSION</tt> or
      # <tt>NAME-VERSION.so</tt>; dpkg-shlibdeps never asks for the
      # information of a library whose name has neither form.
      private def shipped
        (binaries.values.filter_map(&:soname).uniq - @listed).filter_map do |soname|
          name, version = soname.match(/\A(.+)\.so\.(.+)\z/)&.captures || soname.match(/\A(.+)-(\d.*)\.so\z/)&.captures
          "#{name} #{version}\n" if name
        end.join
      end
    end
  end
end
