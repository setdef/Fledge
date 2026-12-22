# frozen_string_literal: true

require "fileutils"
require "rubygems"
require "rubygems/package"
require "tmpdir"
require_relative "../config"
require_relative "../error"
require_relative "command"
require_relative "ruby_starter"

module Fledge
  class Packages
    # A gem of one platform that holds the app folder, with a command for
    # each program. <tt>gem install</tt> and Bundler run each command as
    # Ruby, so it is a Ruby script that starts the program with the words
    # it was given.
    class RubyGem
      # The folder of the gem that holds the app's folder: neither bin nor
      # lib, which RubyGems reads as a gem's commands and Ruby.
      APP = "libexec"

      # The folder of the gem that holds its commands.
      BIN = "exe"

      # The gem named +name+ of +app+, built for +platform+.
      def initialize(app, platform, name)
        @app = app
        @platform = platform
        @name = name
      end

      # Raises Fledge::Error unless RubyGems can take the gem, saying what to write.
      def check
        unless identity.description
          refuse("rubygems needs a description, which a gem requires as its summary. Write description \"What it does\" in #{Config::FILE}, " \
            "or give the gemspec a summary.")
        end
        unless identity.publisher
          refuse("rubygems needs a publisher, which a gem lists as its author. Write publisher \"Example, Inc.\" in #{Config::FILE}, " \
            "or give the gemspec authors.")
        end
        commands.each { |command| command.check(@app) }
        check_with_rubygems
      end

      # The name of the gem's file.
      def file_names
        [specification.file_name]
      end

      # Writes the gem of the built app's +folder+ beside it, working in
      # the folder +work+, and returns its path in an Array.
      def write(folder, work:)
        Dir.mktmpdir("rubygem-", work) do |staging|
          FileUtils.cp_r(folder, File.join(staging, APP), preserve: true)
          files = { File.join("lib", "fledge_app", "#{@name}.rb") => placeholder }
          commands.each { |command| files[File.join(BIN, command.name)] = RubyStarter.new(command.program, @platform, "../#{APP}").source }
          files.each { |path, content| write_file(File.join(staging, path), content) }
          [build(staging, to: File.dirname(folder))]
        end
      end

      private def check_with_rubygems
        silently { Gem::SpecificationPolicy.new(specification).validate }
      rescue Gem::InvalidSpecificationException => e
        refuse("rubygems: RubyGems can't take this gem: #{e.message}")
      end

      private def refuse(message)
        raise Error, "#{File.join(@app.root, Config::FILE)}: packages: #{message}"
      end

      private def identity
        @app.identity
      end

      private def commands
        Command.all(@app, @name)
      end

      private def specification
        Gem::Specification.new do |spec|
          spec.name = @name
          spec.version = identity.version
          spec.platform = gem_platform
          spec.summary = identity.description
          spec.description = identity.long_description || identity.description
          spec.authors = [identity.publisher].compact
          spec.homepage = identity.homepage
          spec.licenses = licenses
          spec.metadata = metadata
          spec.bindir = BIN
          spec.executables = commands.map(&:name)
          spec.require_paths = ["lib"]
        end
      end

      # RubyGems matches x86_64-linux on musl as well as on glibc, so a
      # glibc app's gem says gnu.
      private def gem_platform
        (@platform.os == "linux" && !@platform.musl?) ? "#{@platform}-gnu" : @platform.to_s
      end

      # A gem's licenses are alternatives, so an expression that is one of
      # several is listed as them.
      private def licenses
        license = identity.license or return []
        license.include?("(") ? [license] : license.split(" OR ")
      end

      private def metadata
        links = identity.links
        { "source_code_uri" => links.source, "changelog_uri" => links.changelog, "bug_tracker_uri" => links.issues }.compact
      end

      # RubyGems documents what is in a gem's lib folder, and a gem with no
      # such folder has its whole app documented as it installs.
      private def placeholder
        "# Written by fledge build: #{@name} is the command this gem installs, and has no library.\n"
      end

      private def write_file(path, content)
        FileUtils.mkdir_p(File.dirname(path))
        File.binwrite(path, content)
        File.chmod(0o755, path)
      end

      # Gem::Package reads each file relative to the current folder.
      private def build(staging, to:)
        spec = specification
        spec.files = Dir.glob("**/*", File::FNM_DOTMATCH, base: staging).select { |path| packaged?(File.join(staging, path)) }.sort
        built = silently { Dir.chdir(staging) { File.expand_path(Gem::Package.build(spec)) } }
        FileUtils.mv(built, File.join(to, spec.file_name))
        File.join(to, spec.file_name)
      end

      # A gem holds files and links, and no folder of its own.
      private def packaged?(path)
        File.symlink?(path) || File.file?(path)
      end

      private def silently(&)
        Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new, &)
      end
    end
  end
end
