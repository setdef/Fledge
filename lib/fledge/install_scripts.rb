# frozen_string_literal: true

require_relative "config"
require_relative "error"
require_relative "install_scripts/facts"
require_relative "install_scripts/repository"
require_relative "packages/command"
require_relative "platform"

module Fledge
  # The two scripts that install a console app from its releases on GitHub,
  # <tt>install.sh</tt> on macOS and Linux and <tt>install.ps1</tt> on Windows,
  # so that a person installs the app with one line. A build writes both when
  # <tt>fledge.kdl</tt> has an <tt>install-scripts</tt> node
  # (Config::InstallScripts), and the developer uploads them with each release.
  #
  # They hold nothing that one platform's build alone knows, so every
  # platform's build writes the same bytes. What each does on a person's
  # computer is in the scripts themselves, beside this file.
  #
  # Use it through Fledge::Assembly and <tt>fledge build</tt>.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   # fledge.kdl: install-scripts { platforms x86_64-linux }
  #   app = Fledge::App.at("path/to/project")
  #   Fledge::InstallScripts.for(app, Fledge::Platform.find("x86_64-linux")).file_names
  #   # => ["install.sh", "install.ps1"]
  #--
  # SPDX-SnippetEnd
  #++
  class InstallScripts
    # The scripts' names, in a release and in this class's folder, where each
    # has a word between two <tt>@</tt> for each value a build fills in.
    NAMES = %w[install.sh install.ps1].freeze

    # What to write, in a message about the node.
    LINK = 'links { source "https://github.com/example/alibi" }'

    # A name that is the same in a release as on disk. GitHub puts a period in
    # place of other characters in the name of a release's file. It is also a
    # word that a script can hold in any encoding.
    PLAIN = /\A[A-Za-z0-9_][A-Za-z0-9._+-]*\z/

    # The registry key, under HKEY_CURRENT_USER, that has a person's Path.
    ENVIRONMENT = "Environment"

    # The scripts of an app that asks for none.
    module None # :nodoc:
      extend self

      def check
      end

      def file_names
        []
      end

      def write(_out)
        []
      end
    end

    # The scripts that +app+'s build for +platform+ writes.
    def self.for(app, platform)
      asked = app.config.install_scripts
      asked ? new(app, platform, asked.platforms) : None
    end

    # The scripts of +app+, which its developer publishes for +platforms+, by
    # their names, in a build for +platform+.
    def initialize(app, platform, platforms)
      @app = app
      @platform = platform
      @platforms = Platform::NAMES.intersection(platforms)
    end

    # Raises Fledge::Error unless the scripts can install the app, saying what
    # to write. It is for a build to ask before it compiles anything.
    def check
      refuse_windowed
      unless @platforms.include?(@platform.to_s)
        refuse("platforms lacks #{@platform}, the platform of this build. List every platform you publish: " \
          "platforms #{[*@platforms, @platform.to_s].join(' ')}")
      end
      check_names
      releases
    end

    # The names of the files a build writes.
    def file_names
      NAMES
    end

    # Writes the scripts into the folder +out+, and returns their paths.
    def write(out)
      NAMES.map do |name|
        path = File.join(out, name)
        File.binwrite(path, text(name))
        path
      end
    end

    # The text of the script +name+, which installs from +releases+, by default
    # the project's on GitHub, and on Windows changes the Path in the registry
    # key +environment+, by default the person's.
    def text(name, releases: self.releases, environment: ENVIRONMENT)
      values = { "releases" => releases, "environment" => environment, **Facts.new(app: @app, platforms: @platforms, commands:).to_h }
      File.read(File.join(__dir__.to_s, "install_scripts", name), encoding: Encoding::UTF_8).gsub(/@(\w+)@/) { values.fetch($1.to_s) }
    end

    # The address of the project's releases.
    private def releases
      source = @app.identity.links.source
      repository = Repository.at(source)
      return repository.releases if repository

      why = source ? "#{source} isn't one" : "the project doesn't say where one is"
      refuse("the scripts install from the releases of a repository on GitHub, and #{why}. Write #{LINK}.")
    end

    private def commands
      Packages::Command.unregistered(@app, asked_by: "install-scripts", installer: "an install script")
    end

    private def check_names
      other = [@app.name, *commands.map(&:name)].find { |name| !name.match?(PLAIN) } or return

      refuse("#{other.inspect} isn't a name that a release's files and a script can have: ASCII letters, digits, periods, underscores, " \
        "hyphens, and plus signs, with no punctuation but an underscore first. Give the app such a name, such as name \"alibi\".")
    end

    private def refuse_windowed
      windowed = @app.programs.find { |program| program.identity.windowed? } or return

      refuse("#{windowed.name} is windowed, and an install script installs a command for a terminal. " \
        "Ship a windowed app with installers, such as installers dmg nsis, and delete the install-scripts node.")
    end

    private def refuse(message)
      raise Error, "#{File.join(@app.root, Config::FILE)}: install-scripts: #{message}"
    end
  end
end
