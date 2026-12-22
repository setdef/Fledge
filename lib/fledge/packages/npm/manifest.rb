# frozen_string_literal: true

require_relative "../package"

require "json"
require_relative "../packed_file"

module Fledge
  class Packages
    class Npm < Package
      # The package.json files of an app's packages (npm's "package.json").
      class Manifest
        # The manifests of the packages whose main one is +name+, at
        # +version+, of the app whose identity is +identity+.
        def initialize(name:, version:, identity:)
          @name = name
          @version = version
          @identity = identity
        end

        # The name of the package of the NodePlatform +platform+.
        def platform_name(platform)
          "#{@name}-#{platform}"
        end

        # The package.json of the package of the NodePlatform +platform+,
        # which a package manager installs on that platform alone. Yarn
        # keeps a package in a zip file, which no program runs from, unless
        # it prefers it unplugged.
        def platform_package(platform)
          libc = platform.libc
          json(platform_name(platform), **{ os: [platform.os], cpu: [platform.cpu], libc: libc && [libc], preferUnplugged: true }.compact)
        end

        # The package.json of the main package, whose +commands+ are each a
        # script in bin, and which installs the package of +platforms+ that
        # fits.
        def main_package(commands, platforms)
          author = @identity.publisher
          issues = @identity.links.issues
          json(@name, **{ author:, bugs: issues && { url: issues } }.compact,
            bin: commands.to_h { |command| [command, "bin/#{command}.js"] },
            optionalDependencies: platforms.to_h { |platform| [platform_name(platform), @version] })
        end

        private def json(name, **fields)
          source = @identity.links.source
          common = {
            name:,
            version: @version,
            description: @identity.description,
            license: @identity.license,
            homepage: @identity.homepage,
            repository: source && { type: "git", url: source },
          }.compact
          PackedFile.of("package.json", "#{JSON.pretty_generate(common.merge(fields))}\n")
        end
      end
    end
  end
end
