# frozen_string_literal: true

require_relative "../repeatable_tar_gz"
require_relative "linkless_folder"
require_relative "node_starter"
require_relative "npm/manifest"
require_relative "npm/node_platform"
require_relative "npm_version"
require_relative "package"

module Fledge
  class Packages
    # The two packages a build writes for npm: one of its platform, which
    # holds the app folder, and the main one, whose commands start the app
    # of the platform that was installed. The main one is the same bytes on
    # every platform, so the developer publishes it once, from any of them.
    class Npm < Package
      # npm's limit on a package's name.
      NAME_LIMIT = 214

      # The packages of +app+, built for +platform+, that the
      # Fledge::Config::NpmPackage +asked+ names, with warnings written to
      # +log+.
      def initialize(app, platform, asked, log:)
        super(app, platform, asked.name)
        @unscoped_name = asked.unscoped_name
        @platforms = Fledge::Platform::NAMES.intersection(asked.platforms)
        @log = log
      end

      # Raises Fledge::Error unless npm can take the packages, saying what
      # to write.
      def check
        super
        unless version
          refuse("npm can't take version #{identity.version.inspect}: a version there is three numbers, and a prerelease after a hyphen. " \
            "Write one, such as version \"2.0.0-beta.1\" in #{Config::FILE}.")
        end
        check_platforms
        readme
      end

      # The names of the packages' files.
      def file_patterns
        version ? [file_name(manifest.platform_name(node_platform)), file_name(@name)] : []
      end

      # Writes both packages of the built app's +folder+ beside it, and
      # returns their paths.
      def write(folder, work:, **)
        app = LinklessFolder.new(folder).files
        warn_of_gitignores(app)
        platform_files = [manifest.platform_package(node_platform), *app.map { |file| file.with(path: "app/#{file.path}") }]
        [platform_files, main_files].zip(file_patterns).map do |files, name|
          path = File.join(File.dirname(folder), name.to_s)
          RepeatableTarGz.new(path, kind: "a package for npm").write(files.map { |file| file.with(path: "package/#{file.path}") })
          path
        end
      end

      # A scoped package's command is its name without the scope.
      private def commands
        Command.all(@app, @unscoped_name)
      end

      private def check_platforms
        unless @platforms.include?(@platform.to_s)
          refuse("npm's platforms lacks #{@platform}, the platform of this build. List every platform you publish: " \
            "platforms #{[*@platforms, @platform.to_s].join(' ')}")
        end
        longest = @platforms.map { |name| manifest.platform_name(NodePlatform.of(Fledge::Platform.find(name))) }.max_by(&:length).to_s
        refuse("npm takes a package's name of #{NAME_LIMIT} characters, and #{longest} is longer") if longest.length > NAME_LIMIT
      end

      private def main_files
        platforms = @platforms.map { |name| NodePlatform.of(Fledge::Platform.find(name)) }
        packages = platforms.to_h { |platform| [platform.to_s, manifest.platform_name(platform)] }
        scripts = commands.map do |command|
          PackedFile.of("bin/#{command.name}.js", NodeStarter.new(command.name, command.program.name, packages).source, executable: true)
        end
        # A checkout on Windows can end each line with a carriage return.
        page = [readme].compact.map { |text| PackedFile.of(README, text.gsub("\r\n", "\n")) }
        [manifest.main_package(commands.map(&:name), platforms), *page, *scripts]
      end

      private def warn_of_gitignores(files)
        ignores = files.map(&:path).select { |path| File.basename(path) == ".gitignore" }
        return if ignores.empty?

        @log&.puts "fledge build: warning: the app holds #{ignores.first}#{" and #{ignores.size - 1} more" if ignores.size > 1}, " \
          "and npm renames each .gitignore to .npmignore as it installs a package"
      end

      private def manifest
        Manifest.new(name: @name, version: version.to_s, identity:)
      end

      private def node_platform
        NodePlatform.of(@platform)
      end

      private def version
        NpmVersion.of(identity.version)
      end

      # As npm pack names a package's file.
      private def file_name(name)
        "#{name.delete_prefix('@').tr('/', '-')}-#{version}.tgz"
      end
    end
  end
end
