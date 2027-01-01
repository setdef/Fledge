# frozen_string_literal: true

require_relative "../entry"
require_relative "../error"

module Fledge
  class ShippedLibraries
    # A desktop app's files with the libraries its project lists in
    # <tt>accept-additional-license-obligations { libraries }</tt> (Config::Libraries): the gems'
    # files as Fledge::AppGems has them, as Fledge::Entry values, the
    # project's path gems' files among them, as a ShippedLibraries plan
    # over them changes them. The plan searches
    # with the gems' files as they came, and judges and ships them with
    # the folders of other computers taken out of their run paths
    # (Fledge::RunPaths).
    #
    # The plan finds and judges each library; this puts its copies and
    # the files it changed in place of the gems' own, once the changed
    # files are seen to load the copies (ShippedLibraries#unreached).
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   files = Fledge::ShippedLibraries::AppFiles.new(["libSDL3.0.dylib"], entries:, originals: entries,
    #     platform: Fledge::Platform.find("arm64-darwin"), provided: [], run_paths: Fledge::RunPaths.new(os: "darwin"))
    #   files.problems                  # => []
    #   files.entries("Game").last.path # => "lib/shipped/libSDL3.0.dylib"
    #--
    # SPDX-SnippetEnd
    #++
    class AppFiles
      # Where on this computer each shipped library came from, by its
      # file name in the app (ShippedLibraries#sources).
      attr_reader :sources

      # A plan to ship the libraries +names+ for +platform+, over the
      # gems' files +entries+, which are +originals+ as +run_paths+
      # (a Fledge::RunPaths) cleaned them, with what the runtime
      # +provided+ and the libraries of another app in +held+, if any.
      def initialize(names, entries:, originals:, platform:, provided:, run_paths:, held: nil)
        @entries = entries
        @held = files_of(entries)
        @plan = ShippedLibraries.new(names, files: @held, originals: files_of(originals), run_paths:, platform:, provided:, held:)
        @sources = @plan.sources
      end

      # What keeps the app from shipping the libraries, as lines
      # (ShippedLibraries#problems).
      def problems
        @plan.problems
      end

      def unused # :nodoc:
        @plan.unused
      end

      # The gems' entries, each file the plan changed in place of the
      # gem's own, and each copy under ShippedLibraries::FOLDER. Raises
      # Fledge::Error, naming the app +name+, when the changed files
      # would not load the copies.
      def entries(name)
        unreached = @plan.unreached(@held.merge(changed))
        raise Error, "#{name} can't ship its libraries:\n#{unreached.map { |problem| "  #{problem}" }.join("\n")}" unless unreached.empty?

        kept = @entries.map { |entry| changed.key?(entry.path) ? entry.with(content: changed.fetch(entry.path)) : entry }
        copies = changed.keys.select { |path| path.start_with?("#{FOLDER}/") }.sort
        [*kept, *copies.map { |path| Entry.file(path, changed.fetch(path)) }]
      end

      # +entries+' files, by path.
      private def files_of(entries)
        entries.select { |entry| entry.type == :file }.to_h { |entry| [entry.path, entry.content.to_s] }
      end

      # Every file the plan changed or copied, by its path in the app
      # (ShippedLibraries#files), worked out once.
      private def changed
        @changed ||= @plan.files
      end
    end
  end
end
