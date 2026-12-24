# frozen_string_literal: true

# SPDX-FileComment: Adapted from tasks/license_audit/source_bundle.rb on Fledge's
#   spike/permissive branch (58edf27d27912d062ccfa5c4960533a220c9eb24).
require "fileutils"
require "tmpdir"
require_relative "../../lib/fledge/archive"
require_relative "source_folder/appimage_runtime"
require_relative "source_folder/libfuse"
require_relative "source_folder/nsis"
require_relative "source_folder/outfit"
require_relative "source_folder/programs"
require_relative "source_readme"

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
  #
  # The bundle also holds, from the runtime it is published beside, the
  # sources Outfit's ruby has for code inside a program Fledge adds
  # (#outfit_sources), and it lays its folders out as the runtime's
  # notices/ does. Writing either raises when a path in a BUILD.txt leads
  # to no file.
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

    # The folders of the runtime that hold source of Outfit's ruby for
    # code inside a program Fledge adds, such as glibc's start code in the
    # launcher, each with the map's entry that lists it in
    # source_in_runtime.
    def outfit_sources
      listed = LicenseAudit.entries(@map, @platform).select { |entry| in_runtime?(entry) }.flat_map do |entry|
        Array(entry["source_in_runtime"]).map { |kept| [kept, entry] }
      end
      listed.select { |kept, _entry| kept.start_with?("#{OutfitRuby::FOLDER}/") }.to_h
    end

    # Writes each component's folder into the runtime folder +runtime+,
    # under FOLDER, and returns FOLDER's path there, or nil when the
    # platform ships nothing whose source Fledge publishes. A default
    # runtime's apps hold nothing Outfit rules "opt-in only", so its folder
    # lacks the source of a tool that only makes an app.
    def copy_into(runtime)
      carried = components.select { |entry| @opt_in || LicenseAudit.ruling(entry.fetch("license")) == :both }
      return nil if carried.empty? && own_sources.empty?

      write_folders(folders(carried, own_sources) + outfits(runtime), File.join(runtime, "notices"))
      File.join(runtime, FOLDER)
    end

    # Whether the runtime ships nothing whose source Fledge publishes, so
    # that #write writes no bundle and a release publishes none.
    def empty?
      components.empty? && own_sources.empty? && outfit_sources.empty?
    end

    # Writes the bundle into +directory+, in the file the release of
    # +version+ publishes it as, and returns its path, or nil when the
    # bundle is #empty?. +version+ names the file, a release asset, and
    # nothing in it. +runtime+ is the folder of the runtime it is
    # published beside, which has Outfit's sources and notices.
    def write(directory, version:, runtime:)
      return nil if empty?

      name = Notices.source_bundle(version, @platform, opt_in: @opt_in)
      top = "#{LicenseAudit.runtime_name(@platform, opt_in: @opt_in)}-lgpl-sources"
      path = File.join(directory, name)
      FileUtils.mkdir_p(directory)
      Dir.mktmpdir("source-bundle") do |stage|
        folder = File.join(stage, top)
        FileUtils.mkdir_p(folder)
        held = folders(components, own_sources) + outfits(runtime)
        write_folders(held, folder)
        File.write(File.join(folder, "README.txt"), readme(held, runtime).text)
        Fledge::Archive.pack(folder, to: path)
      end
      path
    end

    # The folders of source of the components +pinned+, and of Fledge's own
    # sources +own+.
    private def folders(pinned, own)
      build = SourceFolder::Build.new(platform: @platform, pins: @sources, downloads: @downloads, commit:)
      pinned.map { |entry| SourceFolder.pinned(entry, build) } + own.map { |entry| SourceFolder::Programs.new(entry, build) }
    end

    # The folders of Outfit's sources that the bundle holds, from +runtime+.
    private def outfits(runtime)
      outfit_sources.map { |kept, entry| SourceFolder::Outfit.new(entry, kept, runtime) }
    end

    # Writes +folders+ into +notices+, and raises when a path in one of
    # their BUILD.txt files leads to no file.
    private def write_folders(folders, notices)
      dangling = folders.map { |folder| folder.write_into(notices) }.flat_map(&:dangling)
      raise dangling.join("\n") unless dangling.empty?
    end

    private def readme(folders, runtime)
      outfit = OutfitRuby.in(runtime, sources: @sources, platform: @platform, opt_in: @opt_in)
      SourceReadme.new(platform: @platform, opt_in: @opt_in, commit:, folders:, outfit:)
    end

    # Whether the runtime holds +entry+'s component: an opt-in runtime
    # holds every one; a default runtime holds none the map marks
    # +optin_only+ and none Outfit rules "opt-in only", but for a tool that
    # only makes an app.
    private def in_runtime?(entry)
      @opt_in || (!entry["optin_only"] && (entry["tool_only"] || LicenseAudit.ruling(entry.fetch("license")) == :both))
    end

    private def commit
      @commit ||= LicenseAudit.commit
    end
  end
end
