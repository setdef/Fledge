# frozen_string_literal: true

require_relative "../vendored_gems"

module Fledge
  class AppAround
    # The gems that were compiled for an app, which has their files and a
    # VendoredGems::Manifest of each: a source for a VendoredGems.
    class Gems # :nodoc:
      # Those of the app called +app+ in +folder+.
      def initialize(folder, app)
        @folder = folder
        @app = app
      end

      # What a message calls the source.
      def to_s
        @app
      end

      # What a message calls what it has of +gem+.
      def name(gem)
        "#{@app}'s #{gem.name}"
      end

      # What a person can do about a gem that was passed over: nothing.
      def advice
        nil
      end

      # The app is the last to have a gem compiled before the compiler, so the
      # build compiles what it passes over.
      def instead(gem)
        "compiles #{gem}"
      end

      # Whether it has a gem of the name of +gem+, whatever its version.
      def has?(gem)
        File.file?(path(gem))
      end

      # The Record of its gem of the name of +gem+. Raises
      # VendoredGems::Record::Unusable for one that can't be used.
      def read(gem)
        VendoredGems::Manifest.read(File.read(path(gem), encoding: Encoding::UTF_8)).record(@folder)
      end

      private def path(gem)
        File.join(@folder, VendoredGems::Manifests.path(gem.name))
      end
    end
  end
end
