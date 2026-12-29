# frozen_string_literal: true

require "digest"
require "json"
require_relative "../gem_dependencies"
require_relative "../platform"

module Fledge
  class VendoredGems
    # What a gem's extension was compiled from and for: everything that,
    # when it changes, could change the compiled files. Two builds with
    # equal origins are one build made twice.
    #
    # [name] The gem's name.
    # [version] Its version.
    # [platform] What it is for: <tt>arm64-darwin</tt> or +ios+.
    # [ruby] The version of the runtime's Ruby.
    # [archive] The SHA-256 of the archive of Outfit's that holds that Ruby,
    #           with its headers and libraries: two archives can hold one
    #           version.
    # [source] The gem's files (+origin+ of each package).
    # [options] The SHA-256 of its build options. An option often holds a
    #           folder of the developer's, so the options themselves are not
    #           kept.
    # [dependencies] The source of each gem its build may require, by that
    #                gem's name and version.
    # [macos] The macOS it was compiled for that is newer than the
    #         runtime's (Platform#macos_required), or +nil+. A file's
    #         origin then says nothing of macOS.
    # [ruby_platform] The RUBY_PLATFORM its build read where that is not the
    #                 compiling computer's (RUBY_PLATFORMS), or +nil+.
    class Origin < Data.define(:name, :version, :platform, :ruby, :archive, :source, :options, :dependencies, :macos, :ruby_platform) # :nodoc:
      # By platform, the RUBY_PLATFORM of a build for another one than the
      # computer's (NativeBuild::TargetPlatform): an iOS runtime's arch. A
      # Mac compiles its own app's gems with its own.
      RUBY_PLATFORMS = { "ios" => "arm64-darwin" }.freeze

      # The Ruby of a platform's runtime: its version, and the SHA-256 of
      # the archive that holds it.
      Ruby = Data.define(:version, :archive)

      # The origin that +gem+, one of +packages+ (by gem), has when it is
      # compiled with the options +args+ for +platform+ and its +ruby+.
      def self.of(gem, packages, args:, platform:, ruby:)
        package = packages.fetch(gem)
        needed = GemDependencies.of(package.spec.dependencies.map(&:name), packages).except(gem)
        new(name: gem.name, version: gem.version, platform: platform.to_s, ruby: ruby.version, archive: ruby.archive, source: package.origin,
          options: Digest::SHA256.hexdigest(JSON.generate(args)), dependencies: needed.to_h { |other, held| [other.to_s, held.origin] },
          macos: platform.macos_required, ruby_platform: RUBY_PLATFORMS[platform.to_s])
      end

      # The origin that +said+, what #to_h gives read back from JSON, holds.
      # Raises KeyError for one that lacks a part, and
      # TypeError for one whose dependencies are of another shape.
      def self.from(said)
        new(name: said.fetch("name"), version: said.fetch("version"), platform: said.fetch("platform"), ruby: said.fetch("ruby"),
          archive: said.fetch("archive"), source: said.fetch("source"), options: said.fetch("options"), dependencies: Hash(said.fetch("dependencies")),
          macos: said["macos"], ruby_platform: said["ruby_platform"])
      end

      # What a file says of it.
      def to_h
        super.compact
      end

      # What a person calls the gem.
      def gem
        "#{name} #{version}"
      end

      # Why compiled files of this origin don't do for +wanted+, as the end
      # of a sentence about them, or +nil+ when they do.
      def misfit(wanted)
        return if self == wanted
        return "is version #{version}, and the app you are building has version #{wanted.version}" if with(version: wanted.version).subject == wanted.subject && version != wanted.version
        return "is for #{gem} on #{platform}, and not for #{wanted.gem} on #{wanted.platform}" unless subject == wanted.subject
        return "was compiled for Ruby #{ruby}, and the app you are building has Ruby #{wanted.ruby}" unless ruby == wanted.ruby
        return "was compiled for another build of Ruby #{ruby} than the app you are building has" unless archive == wanted.archive
        return "was compiled for macOS #{macos || Platform::MACOS_MINIMUM}, and the app you are building needs macOS #{wanted.macos || Platform::MACOS_MINIMUM}" unless macos == wanted.macos
        return "was compiled when RUBY_PLATFORM was not #{wanted.ruby_platform}, which its build may read" unless ruby_platform == wanted.ruby_platform
        return "was compiled from other files than #{gem} has now" unless source == wanted.source
        return "was compiled with other build options than Bundler's settings have for #{name} (build.#{name})" unless options == wanted.options

        "was compiled with another #{changed(wanted).join(' and another ')}, which its build may use"
      end

      # What names the result apart from what it was made of.
      protected def subject
        [name, version, platform]
      end

      # The names of the gems that differ between what this was compiled
      # with and what +wanted+ would be.
      private def changed(wanted)
        differing = (dependencies.to_a - wanted.dependencies.to_a) | (wanted.dependencies.to_a - dependencies.to_a)
        differing.map { |gem, _| gem.split.first.to_s }.uniq.sort
      end
    end
  end
end
