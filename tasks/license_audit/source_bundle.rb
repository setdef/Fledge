# frozen_string_literal: true

# SPDX-FileComment: Adapted from tasks/license_audit/source_bundle.rb on Fledge's
#   spike/permissive branch (58edf27d27912d062ccfa5c4960533a220c9eb24).
require "fileutils"
require "tmpdir"
require_relative "../../lib/fledge/archive"
require_relative "../../lib/fledge/download"
require_relative "../download_cache"

class LicenseAudit
  # The complete corresponding source of a platform's LGPL libraries, of
  # the programs an LGPL library is linked into (the AppImage runtime, and
  # Fledge's launcher and bin/ruby, which hold glibc's start code on ARM64
  # Linux's opt-in runtime), and of a component whose license asks that its
  # source be available (NSIS), in the runtime's own notices/sources/,
  # which every app copies, and as one .tar.gz that each release publishes
  # beside that platform's runtime. The runtime's NOTICES names both.
  #
  # A component Outfit rules "opt-in only" is in an opt-in runtime's
  # folder and bundle. A default runtime has no such component in its
  # folder, since an app copies the folder, but its bundle holds the source
  # of a tool that only makes an app (NSIS), which the runtime holds for
  # fledge build to run and whose license asks that its source be
  # available.
  #
  # For each component of runtime/licenses.yml that has a source pin and
  # ships on the platform, a folder holds the pinned source exactly as
  # downloaded (checked against its SHA-256), the license texts, and a
  # BUILD.txt that says how the runtime's copy was built from it and how
  # to replace that copy. The LGPL asks for the library's source, not the
  # app's: nothing of the app or of Fledge's launcher goes in. The source
  # travels with the app, so that whoever conveys the app conveys the
  # source with it (LGPL-2.1, section 6(a)) whatever becomes of the
  # release's host.
  class SourceBundle
    # Where in a runtime, and so in an app, the sources are.
    FOLDER = "notices/sources"

    # What a runtime carries names no version of Fledge's, so that every
    # release whose runtime is built from the same files publishes it
    # unchanged: the bundle takes none until #write names its file. With
    # +opt_in+, the bundle is the platform's opt-in runtime's (ADR
    # 111), and named for it.
    def initialize(platform:, map: MAP, sources: SOURCES, downloads: DownloadCache.folder, opt_in: false)
      @platform = platform
      @opt_in = opt_in
      @map = YAML.safe_load_file(map)
      @sources = YAML.safe_load_file(sources)
      @downloads = downloads
    end

    # The components that ship in the runtime with a source pin: those
    # the map says only an opt-in runtime has, and those Outfit rules
    # "opt-in only", ship in that one alone, but for a tool that only
    # makes an app.
    def components
      LicenseAudit.entries(@map, @platform).select do |entry|
        entry["source"] && entry.fetch("kind") != "source" && in_runtime?(entry)
      end
    end

    # The sources of Fledge's own programs the runtime carries (the map's
    # own_source), which an opt-in runtime has.
    def own_sources
      LicenseAudit.entries(@map, @platform).select { |entry| entry["own_source"] && @opt_in }
    end

    # Writes each component's folder into the runtime folder +runtime+,
    # under FOLDER, and returns FOLDER's path there, or nil when the
    # platform ships nothing whose source Fledge publishes. A default
    # runtime's apps hold nothing Outfit rules "opt-in only", so its folder
    # lacks the source of a tool that only makes an app.
    def copy_into(runtime)
      carried = components.select { |entry| @opt_in || LicenseAudit.ruling(entry.fetch("license")) == :both }
      return nil if carried.empty? && own_sources.empty?

      folder = File.join(runtime, FOLDER)
      FileUtils.mkdir_p(folder)
      carried.each { |entry| add_component(folder, entry) }
      own_sources.each { |entry| add_own(folder, entry) }
      folder
    end

    # Whether the runtime ships nothing whose source Fledge publishes, so
    # that #write writes no bundle and a release publishes none.
    def empty?
      components.empty? && own_sources.empty?
    end

    # Writes the bundle into +directory+, in the file the release of
    # +version+ publishes it as, and returns its path, or nil when the
    # bundle is #empty?. +version+ names the file, a release asset, and
    # nothing in it.
    def write(directory, version:)
      return nil if empty?

      name = Notices.source_bundle(version, @platform, opt_in: @opt_in)
      top = "#{LicenseAudit.runtime_name(@platform, opt_in: @opt_in)}-lgpl-sources"
      path = File.join(directory, name)
      FileUtils.mkdir_p(directory)
      Dir.mktmpdir("source-bundle") do |stage|
        folder = File.join(stage, top)
        FileUtils.mkdir_p(folder)
        File.write(File.join(folder, "README.txt"), readme)
        components.each { |entry| add_component(folder, entry) }
        own_sources.each { |entry| add_own(folder, entry) }
        Fledge::Archive.pack(folder, to: path)
      end
      path
    end

    private def add_component(top, entry)
      folder = File.join(top, entry.fetch("source"))
      pin = @sources.fetch(entry.fetch("source"))
      source = pin.fetch("source", pin)
      FileUtils.mkdir_p(folder)
      FileUtils.cp(fetch(source.fetch("url"), source.fetch("sha256")), folder)
      FileUtils.cp(Dir.glob(File.join(Notices::NOTICES, entry.fetch("notice"), "*")), folder)
      File.write(File.join(folder, "BUILD.txt"), build_text(entry, pin))
    end

    # Whether the runtime holds +entry+'s component: an opt-in runtime
    # holds every one; a default runtime holds none the map marks
    # +optin_only+ and none Outfit rules "opt-in only", but for a tool that
    # only makes an app.
    private def in_runtime?(entry)
      @opt_in || (!entry["optin_only"] && (entry["tool_only"] || LicenseAudit.ruling(entry.fetch("license")) == :both))
    end

    # Fledge's own source, which no pin names: the folder of the repository
    # the entry's own_source names, with Fledge's license and Ruby's, and
    # BUILD.txt.
    private def add_own(top, entry)
      folder = File.join(top, "fledge-programs")
      FileUtils.mkdir_p(folder)
      FileUtils.cp_r(File.join(ROOT, entry.fetch("own_source")), File.join(folder, File.basename(entry.fetch("own_source"))))
      FileUtils.cp(File.join(ROOT, "LICENSE"), folder)
      FileUtils.cp(Dir.glob(File.join(Notices::NOTICES, "ruby", "*")), folder)
      File.write(File.join(folder, "BUILD.txt"), programs_text)
    end

    private def fetch(url, sha256)
      DownloadCache.new(@downloads).fetch(url, sha256)
    end

    private def readme
      <<~README
        The complete corresponding source code of what Fledge's
        #{@platform}#{' opt-in' if @opt_in} runtime ships, and so every app or installer built with it,
        under a license that asks for its source: its libraries under the GNU
        Lesser General Public License, any program it ships that such a
        library is linked into, and any component under a license that asks
        that its source be available, such as NSIS's LZMA module, under the
        Common Public License. Each folder holds one component's source exactly
        as its publisher released it, its license, and BUILD.txt, which says
        how the runtime's copy was built and how to replace it. Every app
        built with this runtime carries the same folders in #{FOLDER}/.

        #{components.map { |entry| "  #{entry.fetch('source')}/  #{entry.fetch('name')} #{entry.fetch('version')} (#{entry.fetch('license')})" }.join("\n")}

        Fledge: https://github.com/setdef/Fledge (#{commit})
      README
    end

    # The folder and BUILD.txt are the source pin's.
    private def build_text(entry, pin)
      case entry.fetch("source")
      when "appimage-runtime" then appimage_runtime_text(pin)
      when "libfuse" then libfuse_text(pin)
      when "nsis" then nsis_text(pin)
      when "glibc" then raise "glibc's source is Outfit's, in notices/outfit/sources/glibc/, and no pin of Fledge's"
      else raise "no build instructions for #{entry.fetch('source')}"
      end
    end

    private def appimage_runtime_text(pin)
      require_relative "../runtime_builder/appimage_runtime"
      source = pin.fetch("source")
      squashfuse = @sources.fetch("squashfuse")
      zlib = @sources.fetch("appimage-zlib")
      packages = @sources.fetch("alpine-packages")
      small = RuntimeBuilder::AppImageRuntime::SMALL.join(" ")
      <<~BUILD
        tools/appimage-runtime in Fledge's #{@platform} runtime is AppImage's
        type 2 runtime, release #{pin.fetch('version')}, as Fledge's tasks/runtime_builder.rb
        (RuntimeBuilder::AppImageRuntime) built it at Fledge commit #{commit}
        from the commit #{pin.fetch('commit')} of
        https://github.com/AppImage/type2-runtime, whose source is
        #{File.basename(source.fetch('url'))} in this folder (SHA-256 #{source.fetch('sha256')},
        from #{source.fetch('url')}). fledge build puts it, unchanged, at the
        front of every AppImage it writes.

        It was built in Alpine Linux 3.24 with its packages gcc #{packages.fetch('gcc')},
        musl-dev #{packages.fetch('musl-dev')}, zstd-static #{packages.fetch('zstd-static')}, mimalloc2-dev #{packages.fetch('mimalloc2-dev')},
        meson #{packages.fetch('meson')}, and samurai #{packages.fetch('samurai')}, as AppImage's own
        scripts/common/install-dependencies.sh and scripts/build-runtime.sh
        build it, from these, each checked by its SHA-256:

          zlib #{zlib.fetch('version')}, #{zlib.fetch('url')} (#{zlib.fetch('sha256')})
          libfuse #{@sources.fetch('libfuse').fetch('version')}, ../libfuse/
          squashfuse #{squashfuse.fetch('version')}, #{squashfuse.fetch('url')} (#{squashfuse.fetch('sha256')})

        with PREFIX a folder of the build's own, and TYPE2 the folder this
        folder's archive unpacks into:

          (zlib)        ./configure --static --prefix=PREFIX && make && make install
          (libfuse)     meson setup build --prefix=PREFIX --libdir=lib #{RuntimeBuilder::AppImageRuntime::LIBFUSE_OPTIONS.join(' ')}
                        ninja -C build install
          (squashfuse)  PKG_CONFIG_PATH=PREFIX/lib/pkgconfig ./configure --prefix=PREFIX
                          --with-zlib=PREFIX #{RuntimeBuilder::AppImageRuntime::SQUASHFUSE_OPTIONS.join(' ')}
                          CFLAGS="#{small}" LDFLAGS=-static
                        make && make install && cp *.h PREFIX/include/squashfuse/
          (runtime)     in TYPE2/src/runtime, with its version file naming the commit:
                        make runtime CC="cc -IPREFIX/include -IPREFIX/include/squashfuse -IPREFIX/include/fuse3 -LPREFIX/lib"
                        strip --strip-debug --strip-unneeded runtime
                        and the bytes AI\\x02 written at offset #{RuntimeBuilder::AppImageRuntime::MAGIC_OFFSET}, as build-runtime.sh writes them

        libfuse is built as its authors released it, without
        TYPE2/patches/libfuse/mount.c.diff, which AppImage's scripts apply to
        the libfuse they build, and which does not apply to libfuse #{@sources.fetch('libfuse').fetch('version')}.

        libfuse is under the GNU Lesser General Public License, version 2.1, and
        is linked into this program, so this folder and ../libfuse/ are what its
        section 6(a) asks for: to replace libfuse, build libfuse (modified or not)
        as above, link the runtime against it the same way, and put the program
        at the front of the app's AppImage in place of this one (or into
        tools/appimage-runtime, before fledge build runs).
      BUILD
    end

    private def libfuse_text(pin)
      <<~BUILD
        libfuse #{pin.fetch('version')}, #{File.basename(pin.fetch('url'))} in this folder (SHA-256
        #{pin.fetch('sha256')}, from #{pin.fetch('url')}), is the
        libfuse that AppImage's type 2 runtime links statically into
        tools/appimage-runtime, unchanged, built with meson as a static
        library; ../appimage-runtime/BUILD.txt says how, and how to rebuild
        the runtime with it, or with another libfuse.
      BUILD
    end

    private def nsis_text(pin)
      source = pin.fetch("source")
      binary = pin.fetch("binary")
      <<~BUILD
        tools/nsis/ in Fledge's #{@platform} runtime holds files of NSIS
        #{pin.fetch('version')}'s release for Windows, #{File.basename(binary.fetch('url'))} (SHA-256
        #{binary.fetch('sha256')}, from #{binary.fetch('url')}),
        unchanged: makensis, which fledge build runs to compile an app's setup
        program, and the stub, plug-ins, and Modern UI it compiles one from.
        NSIS built that release from #{File.basename(source.fetch('url'))}, which is in
        this folder (SHA-256 #{source.fetch('sha256')}, from
        #{source.fetch('url')}).

        A setup program built on an opt-in runtime begins with NSIS's stub for
        solid LZMA compression, and makensis holds LZMA's compressor. NSIS's
        LZMA module is under the Common Public License, version 1.0; its
        section 3 asks that a program distributed in object code say that its
        source is available and how to get it. This folder is that source.
      BUILD
    end

    # How Fledge's launcher and bin/ruby were built, which is how to link
    # them again with another glibc (LGPL-2.1, section 6(a)).
    private def programs_text
      require_relative "../runtime_builder"
      launcher = RuntimeBuilder::OutfitLinux::LAUNCHER_FILES.join(" ")
      ruby = RuntimeBuilder::OutfitLinux::RUBY_FILES.join(" ")
      compile = [*RuntimeBuilder::WARNINGS, *RuntimeBuilder::Hardening::COMPILE.fetch(:glibc)].join(" ")
      link = RuntimeBuilder::Hardening::LINK.fetch(:glibc).join(" ")
      <<~BUILD
        The launcher and bin/ruby in Fledge's #{@platform} opt-in runtime are programs Fledge
        compiled from the files of launcher/ in this folder, which are the
        files of runtime/launcher/ at Fledge commit #{commit}
        (https://github.com/setdef/Fledge/tree/#{commit}), with the GCC of the
        manylinux_2_28 image that runtime/sources.yml pins, and glibc 2.28.
        Each holds glibc's start code, sysdeps/aarch64/start.S, linked in by
        GCC, which is under the GNU Lesser General Public License, version 2.1
        (or later), and which glibc 2.28's source, in ../../outfit/sources/glibc/,
        holds. LGPL-2.1, section 6(a), asks that whoever receives these programs
        can link them again with a modified glibc, so this folder and that one
        are what it asks for.

        With RUBY the runtime's own folder, whose include/ has Ruby's headers
        (ARCH is the folder of them that holds ruby/config.h), and LIBRUBY the
        file name of the library in RUBY/lib, which Ruby's LIBRUBY_SONAME names,
        compile each file in launcher/ with

          cc -std=gnu11 -O2 #{compile} -isystem ARCH -isystem RUBY/include/ruby-* -I launcher FLAGS -c FILE -o FILE.o

        where FLAGS is -DFLEDGE_LIBRUBY=\\"LIBRUBY\\" for the launcher's files and none
        for bin/ruby's, and link them against the glibc you want with

          launcher:  cc #{launcher.split.map { |file| file.sub('.c', '.o') }.join(' ')} #{link} -static-libgcc -ldl -o launcher
          bin/ruby:  cc #{ruby.split.map { |file| file.sub('.c', '.o') }.join(' ')} #{link} -static-libgcc -LRUBY/lib -Wl,-rpath-link,RUBY/lib -lruby -ldl -Wl,--disable-new-dtags,-rpath,'$ORIGIN/../lib' -o bin/ruby

        and then strip --strip-unneeded each. Put them in the runtime, or in the
        app, in place of the programs they replace.

        The launcher's own files are Fledge's, under the MIT License, in this
        folder's LICENSE; its rb_main, and bin/ruby, are Ruby's main.c with
        Fledge's code in it, under Ruby's license, in COPYING and BSDL here.
      BUILD
    end

    private def commit
      @commit ||= LicenseAudit.commit
    end
  end
end
