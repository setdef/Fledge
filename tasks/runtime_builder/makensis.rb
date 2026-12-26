# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

require "etc"
require "fileutils"
require_relative "../license_audit"
require_relative "../../lib/fledge/archive"
require_relative "../../lib/fledge/makensis"

class RuntimeBuilder
  # NSIS's compiler, makensis, for the Macs and the Linux computers that
  # build a Windows app: NSIS releases it for Windows alone, and the Windows
  # runtime holds that one. This one is built from the source of the same
  # release, by NSIS's build tool with its default options, since a setup
  # program's stubs, which the Windows runtime holds too, read only what a
  # makensis with their options writes.
  #
  # It is no part of a runtime. It is built with the runtime of its
  # platform because that build is where the compiler is: on a Mac, and in
  # Alpine, where it links musl, libstdc++, and zlib statically, so that one
  # program runs on every Linux of its processor.
  class Makensis
    # The program's name in its archive.
    PROGRAM = Fledge::Makensis::PROGRAM

    # What NSIS's SConstruct builds besides makensis, which needs a compiler
    # for Windows.
    SKIPPED = %w[SKIPSTUBS SKIPPLUGINS SKIPUTILS SKIPMISC].map { |list| "#{list}=all" }.freeze

    # What takes the place of musl's iconv_open for makensis, and why.
    ICONV = File.join(__dir__, "makensis_iconv.c")

    # A library linked into the program, or NSIS itself: its +name+,
    # +version+, SPDX +license+, where it comes from (+download+), and the
    # folder of runtime/notices/ that holds its text, or +nil+ for a license
    # that asks for none.
    Part = Data.define(:name, :version, :license, :download, :notice)

    # Whether +platform+'s runtime build builds it.
    def self.builds_on?(platform)
      %w[arm64-darwin x86_64-linux-musl aarch64-linux-musl].include?(platform.name)
    end

    # +builder+ fetches the pins and runs each step, in +build_dir+.
    def initialize(builder:, build_dir:)
      @builder = builder
      @build_dir = build_dir
    end

    # Writes to +output+ the archive of the program and its notices, and
    # returns it.
    def call(output)
      refuse_unruled
      FileUtils.rm_rf(@build_dir)
      source = unpack(nsis.fetch("source"), "nsis")
      program = build(source)
      check(program)
      folder = File.join(@build_dir, "archive", "fledge-makensis-#{@builder.platform.name}")
      FileUtils.mkdir_p(folder)
      FileUtils.cp(program, File.join(folder, PROGRAM))
      FileUtils.chmod(0o755, File.join(folder, PROGRAM))
      File.write(File.join(folder, "NOTICES.txt"), notices)
      Fledge::Archive.pack(folder, to: output)
      size = File.size(output)
      raise "#{output} has #{size} bytes, and fledge build says it has less than #{Fledge::Makensis::MOST}" if size > Fledge::Makensis::MOST

      output
    end

    # What the program is made of. On a Mac the rest is the system's.
    def parts
      nsis_part = Part.new(name: "NSIS's compiler, makensis", version: nsis.fetch("version").to_s, license: "Zlib AND bzip2-1.0.6 AND CPL-1.0",
        download: nsis.dig("source", "url"), notice: "nsis")
      static? ? [nsis_part, *linked] : [nsis_part]
    end

    private def linked
      zlib = sources.fetch("appimage-zlib")
      [
        Part.new(name: "zlib, linked into it", version: zlib.fetch("version").to_s, license: "Zlib", download: zlib.fetch("url"), notice: "zlib"),
        Part.new(name: "musl, the C library linked into it", version: alpine("musl-dev"), license: "MIT", download: "https://musl.libc.org/", notice: "musl"),
        Part.new(name: "GCC's runtime libraries (libstdc++, libgcc), linked into it", version: alpine("gcc"),
          license: "GPL-3.0-or-later WITH GCC-exception-3.1", download: "https://gcc.gnu.org/", notice: nil),
        Part.new(name: "Fledge's iconv_open, linked into it", version: LicenseAudit.commit, license: "MIT",
          download: "https://github.com/setdef/Fledge/blob/#{LicenseAudit.commit}/tasks/runtime_builder/#{File.basename(ICONV)}", notice: "fledge"),
      ]
    end

    # Raises when Outfit hasn't ruled on the license of one of #parts. One
    # it rules "opt-in only" is allowed here, as it is for the makensis.exe
    # of a default Windows runtime: the program only makes an app, and no
    # app or installer holds any of it (ADR 111).
    private def refuse_unruled
      parts.each do |part|
        raise "Outfit hasn't ruled on #{part.license}, the license of #{part.name}" unless LicenseAudit.ruling(part.license)
      end
    end

    private def build(source)
      scons = File.join(unpack(sources.fetch("scons"), "scons"), "scripts", "scons.py")
      # A build whose SOURCE_DATE_EPOCH is set defines a constant that NSIS's
      # own releases lack.
      @builder.run({ "SOURCE_DATE_EPOCH" => nil }, "python3", scons, "-j#{Etc.nprocessors}", *version, *SKIPPED, *flags, PROGRAM, chdir: source)
      File.join(source, "build", "urelease", PROGRAM, PROGRAM)
    end

    # NSIS's build takes its version from these, and calls itself by the
    # day it is built without them; a setup program holds the version.
    private def version
      major, minor = nsis.fetch("version").to_s.split(".")
      ["VERSION=#{nsis.fetch('version')}", "VER_MAJOR=#{major}", "VER_MINOR=#{minor}"]
    end

    private def flags
      unless static?
        minimum = "-mmacosx-version-min=#{Fledge::Platform::MACOS_MINIMUM}"
        return ["APPEND_CCFLAGS=#{minimum}", "APPEND_LINKFLAGS=#{minimum}"]
      end

      zlib = install_zlib
      ["APPEND_CPPPATH=#{File.join(zlib, 'include')}", "APPEND_LIBPATH=#{File.join(zlib, 'lib')}", "APPEND_LINKFLAGS=-static -Wl,--wrap=iconv_open #{compile_iconv}"]
    end

    private def compile_iconv
      object = File.join(@build_dir, "iconv.o")
      @builder.run("cc", "-std=c11", *WARNINGS, "-O2", "-c", ICONV, "-o", object)
      object
    end

    # zlib as a static library, in a folder this returns.
    private def install_zlib
      source = unpack(sources.fetch("appimage-zlib"), "zlib")
      prefix = File.join(@build_dir, "prefix")
      @builder.run("./configure", "--static", "--prefix=#{prefix}", chdir: source)
      @builder.run("make", "-j#{Etc.nprocessors}", "install", chdir: source)
      prefix
    end

    # Runs the program, which must say it is the pinned version: a setup
    # program holds what it says. It says nothing without the stubs of
    # NSIS's release, which it reads as it starts.
    private def check(program)
      release = @builder.fetch(*nsis.fetch("binary").values_at("url", "sha256"))
      folder = File.join(@build_dir, "release")
      @builder.run("python3", "-m", "zipfile", "-e", release, folder)
      said = @builder.capture({ "NSISDIR" => File.join(folder, "nsis-#{nsis.fetch('version')}") }, program, "-VERSION").strip
      raise "#{program} says it is NSIS #{said}, not v#{nsis.fetch('version')}" unless said == "v#{nsis.fetch('version')}"
    end

    # The notices say where NSIS's source is, which the CPL-1.0 asks of
    # whoever gives a person the program. They name no version of Fledge's,
    # as a runtime's don't, since a later release publishes the same file.
    private def notices
      entries = parts.map { |part| "#{part.name}\n  Version: #{part.version}\n  License: #{part.license}\n  Source: #{part.download}\n" }
      <<~NOTICES
        makensis, for a computer that builds a Windows app with Fledge

        This is NSIS's compiler (https://nsis.sourceforge.io), which Fledge
        (https://github.com/setdef/Fledge) built, unchanged, from the source
        NSIS released. fledge build runs it to write an app's setup program,
        and puts it in no app. The people below wrote it, under the licenses
        named, whose texts follow.

        #{entries.join("\n")}
        NSIS's LZMA module is under the Common Public License, version 1.0.
        Its source code, with the rest of NSIS's, is available from Fledge, in
        each release that publishes this file, where VERSION is the release's:

          #{LicenseAudit::Notices::RELEASES}/vVERSION/#{LicenseAudit::Notices.source_bundle('VERSION', 'x64-mingw-ucrt')}

        #{texts.join("\n")}
      NOTICES
    end

    private def texts
      parts.filter_map(&:notice).flat_map do |folder|
        files = (folder == "fledge") ? [File.join(ROOT, "LICENSE")] : Dir.glob(File.join(LicenseAudit::Notices::NOTICES, folder, "*"))
        files.map { |path| "=== #{folder}/#{File.basename(path)}\n\n#{File.read(path, encoding: 'UTF-8').strip}\n" }
      end
    end

    # Whether the program links its libraries statically, as on Linux.
    private def static? = @builder.platform.musl?

    private def sources = @builder.sources

    private def nsis = sources.fetch("nsis")

    # The upstream version of the package +name+ that Alpine builds with.
    private def alpine(name)
      sources.dig("alpine-packages", name).sub(/-r\d+\z/, "")
    end

    private def unpack(pin, name)
      archive = @builder.fetch(pin.fetch("url"), pin.fetch("sha256"))
      folder = File.join(@build_dir, name)
      FileUtils.mkdir_p(folder)
      @builder.run("tar", "-xf", archive, "-C", folder, "--strip-components=1", "--no-same-owner")
      folder
    end
  end
end
