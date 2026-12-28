# frozen_string_literal: true

require_relative "../compiled_gem"
require_relative "../entry"
require_relative "manifest"
require_relative "origin"

module Fledge
  class VendoredGems
    # The Manifest of each gem that a build compiled for an app, for the
    # Fledge that the app holds.
    class Manifests # :nodoc:
      # The folder of an app that has them.
      FOLDER = "tools/fledge/gems"

      # The path in an app of the Manifest of the gem named +name+. An app has
      # one version of a gem.
      def self.path(name)
        "#{FOLDER}/#{name}.json"
      end

      # For the compiled gems among +gems+ (packages by gem) of an app for
      # +platform+, whose gem folder is +gem_dir+ and which has files at
      # +paths+. They were compiled with +args+, build options by a gem's name,
      # and +beside+ them were the packages that a build could use.
      def initialize(gems, beside:, args:, platform:, gem_dir:, paths:)
        @compiled = gems.select { |_, package| package.is_a?(CompiledGem) }
        @beside = beside
        @args = args
        @platform = platform
        @gem_dir = gem_dir
        @paths = paths.to_set
      end

      # The entry of each Manifest, for gems that were compiled for +ruby+
      # (Origin::Ruby).
      def entries(ruby)
        @compiled.map do |gem, compiled|
          origin = Origin.of(gem, @beside, args: @args.fetch(gem.name, []), platform: @platform, ruby:)
          Entry.file(Manifests.path(gem.name), Manifest.of(compiled, origin:, gem_dir: @gem_dir, paths: @paths).to_s)
        end
      end
    end
  end
end
