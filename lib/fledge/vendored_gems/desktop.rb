# frozen_string_literal: true

require_relative "../entry"
require_relative "../native_build"
require_relative "../run_paths"
require_relative "layout"

module Fledge
  class VendoredGems
    # The compiled gems of a VendoredGems for a desktop app, as
    # Fledge::NativeBuild makes them.
    class Desktop # :nodoc:
      # For an app that no kept gem is for: one of another system.
      class None # :nodoc:
        # No compiled gem.
        def compiled(_packages, build_args:, only: [])
          {} # : Hash[locked_gem, CompiledGem]
        end

        # Nothing to say of any gem.
        def reason(_gem)
          nil
        end
      end

      # Turns the gems of +store+, the VendoredGems of the Fledge::Platform
      # +platform+, into compiled gems, for an app that runs on Linux as old as
      # +floor+ (Fledge::LinuxFloor, or +nil+ elsewhere). +holder+ is the name
      # of the app that has them, when an app has.
      def initialize(store, platform, floor: nil, holder: nil)
        @store = store
        @platform = platform
        @floor = floor
        @holder = holder
      end

      # The Fledge::CompiledGem of each of +packages+ whose extension is
      # kept, by gem, judged as one that was compiled now: of +only+ those
      # gems (default: every one).
      def compiled(packages, build_args:, only: packages.keys)
        @store.records(packages, build_args:, only:).to_h do |gem, record|
          package = packages.fetch(gem) # : uncompiled
          compiled = NativeBuild.compiled(gem, package, built: shipping(record, "built"), extensions: shipping(record, "extensions"),
            extension_dir: record.files(Layout::FOLDER).map(&:path).join, build_args: build_args.fetch(gem.name, []), platform: @platform, floor: @floor, holder: @holder)
          [gem, compiled]
        end
      end

      private def shipping(record, kind)
        NativeBuild::BuiltFiles.shipping(record.files(kind))
      end

      # Why +gem+ isn't among #compiled (VendoredGems#reason).
      def reason(gem)
        @store.reason(gem)
      end

      # What a build says of the gems (VendoredGems#notes).
      def notes
        @store.notes
      end

      # Keeps +compiled+, a Fledge::CompiledGem of +gem+, with only the run
      # paths relative to each file, as an app ships it, in the Folder +into+.
      def keep(gem, compiled, into:, hidden:)
        run_paths = RunPaths.new(os: @platform.os)
        entries = { "built" => compiled.built, "extensions" => compiled.extensions }.transform_values { |files| run_paths.relative(files) }
        @store.keep(gem, into:, entries: { Layout::FOLDER => [Entry.directory(compiled.extension_dir)], **entries }, hidden:)
      end
    end
  end
end
