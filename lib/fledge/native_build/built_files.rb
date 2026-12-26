# frozen_string_literal: true

require_relative "../binary"
require_relative "../gem_folder"
require_relative "cargo_host"

module Fledge
  class NativeBuild
    # What a gem's build left in its folder, which ships beside the gem's
    # own files, and what of it Ruby may load, which the checks read.
    #
    # RubyGems leaves a gem's folder as its build left it: an extconf.rb's
    # Makefile installs the extension into the gem's first require path,
    # and RubyGems then runs <tt>make clean</tt>; a Rakefile's build is
    # left whole, wherever it wrote; only the build's logs are removed
    # (Gem::Ext::ExtConfBuilder.build, Gem::Ext::RakeBuilder.build, and
    # Gem::Ext::Builder#build_extension, at RubyGems 4.1.0.beta2). So
    # under <tt>bundle exec</tt> a gem's Ruby may read, by its path, any
    # file its build left: the library ffi-compiler leaves for ffi_lib in
    # <tt>ext/ARCH-OS</tt>, or data an extconf.rb generates. Every such
    # file ships at its path, but those the build wrote for its own use
    # (OWN_USE) and those Cargo built to run while the gem compiled
    # (CargoHost); the linkage and floors checks read those in the gem's
    # require paths and the shared libraries, which Ruby, ffi, and fiddle
    # open.
    module BuiltFiles # :nodoc:
      # The names of shared libraries, which ffi_lib, Fiddle.dlopen, and
      # require open by path: Ruby's DLEXT on each platform (+so+,
      # +bundle+, +dll+), and ffi's LIBSUFFIX (+so+, +dylib+, +dll+), with
      # the version numbers a library's file name may carry.
      LIBRARY = /\.(?:so(?:\.\d+)*|bundle|dylib|dll)\z/

      # The files a build writes for its own use, which no app loads:
      # mkmf's Makefile and log, RubyGems' log, an autotools build's log
      # and status script, the objects and static archives a link reads,
      # and the folder of debug symbols dsymutil writes beside a library
      # (<tt>NAME.bundle.dSYM</tt>), which only a debugger reads. Many
      # hold the folders of the computer that ran the build, some of which
      # differ with each build.
      OWN_USE = %r{(?:\A|/)(?:Makefile|mkmf\.log|gem_make\.out|config\.log|config\.status)\z|\.(?:o|a)\z|\.dSYM/}

      # The entries of what the build wrote into +gem_dir+, the folder it
      # built +package+ in, with paths relative to it: each file or link
      # the package does not hold as it is there (+holds?+ of each
      # package: for a gem from a server, the same bytes; for a git or
      # path gem, whose build copied its folder keeping times, the same
      # size and time, so that only what the build wrote is read). Git's
      # files, such as a submodule's <tt>.git</tt>, are never the
      # build's, and a file OWN_USE names is never read.
      #
      # Of a CMake build tree the build left (Fledge::GemFolder#build_tree?),
      # such as Lota's <tt>ext/lota/build</tt>, only what Ruby may load
      # (::loaded) is the gem's, and the rest is never read, unless
      # +whole+: the build tree of a path gem inside the project, which
      # ships all a build wrote there. +cross+ says that the build was for
      # another platform than the computer's.
      def self.of(package, gem_dir, whole: false, cross: false)
        copy = GemFolder.new(gem_dir)
        host = CargoHost.in(copy, cross:)
        wrote = copy.paths.reject { |path| path.match?(OWN_USE) || package.holds?(path, copy) || host.built?(path) }
        trees, rest = wrote.partition { |path| !whole && copy.build_tree?(path) }
        outside = copy.entries(rest).reject { |entry| entry.type == :directory }
        folders = package.spec.require_paths
        candidates = trees.select { |path| path.match?(LIBRARY) || folders.any? { |folder| path.start_with?("#{folder}/") } }
        inside = copy.entries(candidates).reject { |entry| entry.type == :directory }
        outside + (loaded(outside + inside, folders) & inside)
      end

      # +entries+ without the files a build writes for its own use (OWN_USE),
      # and without what Cargo built for the computer that built them, one of
      # another platform when +cross+ is true.
      def self.shipping(entries, cross: false)
        files = entries.select { |entry| entry.type == :file }.to_h { |entry| [entry.path, entry] }
        host = CargoHost.new(files.keys, cross:) { |path| files.fetch(path).content.to_s }
        entries.reject { |entry| entry.path.match?(OWN_USE) || host.built?(entry.path) }
      end

      # +entries+ with each program and shared library of Linux's executable, as
      # a compiler there leaves it, for a build on Windows, whose disk doesn't
      # record that.
      def self.executable(entries)
        entries.map { |entry| (entry.type == :file && Binary.format_of(entry.content.to_s.byteslice(0, 8).to_s) == :elf) ? entry.with(mode: 0o755) : entry }
      end

      # Those of +entries+, from ::of, that Ruby may load: each in one of
      # +folders+, the gem's require paths, and each shared library
      # elsewhere, but a build tree's copy of one the build installed in a
      # require path, byte for byte, which Ruby loads from there.
      def self.loaded(entries, folders)
        inside = entries.select { |entry| folders.any? { |folder| entry.path.start_with?("#{folder}/") } }
        installed = inside.map { |entry| entry.content.to_s }
        entries.select do |entry|
          inside.include?(entry) ||
            (entry.path.match?(LIBRARY) && !installed.include?(entry.content.to_s))
        end
      end
    end
  end
end
