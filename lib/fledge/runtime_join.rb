# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "tmpdir"
require_relative "archive"
require_relative "error"
require_relative "runtime_contents"

module Fledge
  # Makes a runtime of an archive of Outfit's ruby (ADR 110) and a kit,
  # which is what Fledge adds to that ruby or changes in it. Each runtime
  # that Fledge's CI builds is made by it.
  class RuntimeJoin
    # The file at a kit's top that gives the URL and SHA-256 of the
    # archive of Outfit's the kit was built on. No runtime holds it.
    MANIFEST = "fledge-kit.json"

    # What a mode may say in a runtime: nobody but a file's owner may write
    # it, whatever an archive's header says, as Outfit's Windows ruby says
    # anyone may.
    MODES = 0o755

    # What starts the name of each folder a join works in, beside what it
    # writes, so that one a stopped process left says what it was.
    WORK = ".fledge-join-"

    # Where a runtime keeps Outfit's notices and SBOM.
    NOTICES = "notices/outfit"

    # The folder of a Windows runtime that holds its ruby.
    WINDOWS_RUBY = "ruby/"

    # The path in a runtime of what is at +path+ in Outfit's ruby, when
    # the runtime keeps its ruby in +folder+: Outfit's notices/ moves to
    # NOTICES, the ruby's description stays at the runtime's top, and
    # everything else goes into +folder+.
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::RuntimeJoin.path("bin/ruby.exe", folder: "ruby/") # => "ruby/bin/ruby.exe"
    #   Fledge::RuntimeJoin.path("notices/sbom.spdx.json", folder: "ruby/") # => "notices/outfit/sbom.spdx.json"
    #--
    # SPDX-SnippetEnd
    #++
    def self.path(path, folder:)
      top, below = path.split("/", 2)
      return [NOTICES, below].compact.join("/") if top == "notices"

      (path == RuntimeContents::DESCRIPTION) ? path : "#{folder}#{path}"
    end

    # The join for +platform+'s runtimes.
    def initialize(platform)
      @folder = platform.windows? ? WINDOWS_RUBY : ""
    end

    # The folder of the runtime that holds Outfit's ruby, as a prefix of
    # its paths: WINDOWS_RUBY, or empty for the runtime's own folder.
    attr_reader :folder

    # Lays the ruby in the archive +outfit+ out in the folder +into+, which
    # it creates, as a runtime holds it.
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::RuntimeJoin.new(platform).unpack("ruby-4.1.0.macos.tar.gz", into: "stage")
    #--
    # SPDX-SnippetEnd
    #++
    def unpack(outfit, into:)
      FileUtils.mkdir_p(into)
      Dir.mktmpdir(WORK, File.dirname(into)) do |work|
        Archive.unpack(outfit, into: work)
        ruby = File.join(work, Dir.children(work).fetch(0))
        Dir.children(ruby).each { |name| move(File.join(ruby, name), File.join(into, self.class.path(name, folder: @folder))) }
      end
    end

    # Writes to +to+ the runtime that the archives +kit+ and +outfit+ make,
    # with the kit's top folder as its own, and returns +to+. Modes (within
    # MODES) and links are those the two archives' headers give, and +to+
    # is written whole or left as it was.
    #
    # Raises Fledge::Error when +outfit+ is not the archive the kit was
    # built on, or either archive can't be read.
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::RuntimeJoin.new(platform).call(kit: "kit.tar.gz", outfit: "ruby.tar.gz", to: "runtime.tar.gz")
    #--
    # SPDX-SnippetEnd
    #++
    def call(kit:, outfit:, to:)
      manifest = Archive.names(kit).find { |name| File.basename(name) == MANIFEST } or raise Error, "#{kit} is no kit: it holds no #{MANIFEST}"
      top = File.dirname(manifest)
      refuse_another(kit, manifest, outfit)
      FileUtils.mkdir_p(File.dirname(to))
      Dir.mktmpdir(WORK, File.dirname(to)) do |work|
        stage = File.join(work, top)
        unpack(outfit, into: stage)
        Archive.unpack(kit, into: work)
        FileUtils.rm(File.join(stage, MANIFEST))
        joined = File.join(work, "joined#{Archive::TAR_GZ}")
        Archive.pack(stage, to: joined, known: known(outfit, kit))
        File.rename(joined, to)
      end
      to
    end

    private def refuse_another(kit, manifest, outfit)
      tested = JSON.parse(Archive.read(kit, manifest)).fetch("outfit")
      actual = Digest::SHA256.file(outfit).hexdigest
      return if actual == tested.fetch("sha256")

      raise Error, "#{outfit} has SHA-256 #{actual}, but #{kit} was tested with #{tested.fetch('url')}, " \
        "whose SHA-256 is #{tested.fetch('sha256')}."
    end

    private def move(from, to)
      FileUtils.mkdir_p(File.dirname(to))
      File.rename(from, to)
    end

    private def known(outfit, kit)
      ruby = below_top(outfit).to_h { |path, entry| [self.class.path(path, folder: @folder), entry] }
      ruby.merge(below_top(kit).to_h).transform_values { |entry| within(entry) }
    end

    private def within(entry)
      (entry.type == :symlink) ? entry : entry.with(mode: entry.mode & MODES)
    end

    private def below_top(archive)
      Archive::Headers.read(archive).filter_map do |entry|
        path = entry.path.split("/", 2)[1]
        [path, entry] if path
      end
    end
  end
end
