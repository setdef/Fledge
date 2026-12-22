# frozen_string_literal: true

require_relative "config"
require_relative "error"
require_relative "packages/command"
require_relative "packages/npm"
require_relative "packages/ruby_gem"
require_relative "packages/wheel"

module Fledge
  # The packages <tt>fledge.kdl</tt>'s +packages+ node asks a build for,
  # which a developer publishes to a package manager's registry so that
  # people can install the app with it. Each is written beside the app's
  # archive from the signed app folder, and holds it whole.
  #
  # A package installs commands, so an app with a windowed program gets
  # none (#check).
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
  #   # fledge.kdl: packages { rubygems "alibi" }
  #   app = Fledge::App.at("path/to/project")
  #   Fledge::Packages.for(app, Fledge::Platform.find("x86_64-linux")).file_patterns
  #   # => ["alibi-1.2.3-x86_64-linux-gnu.gem"]
  #--
  # SPDX-SnippetEnd
  #++
  class Packages
    # The packages +app+'s build for +platform+ writes, with their
    # warnings written to +log+.
    def self.for(app, platform, log: nil)
      asked = app.config.packages
      rubygems = asked&.rubygems
      npm = asked&.npm
      pypi = asked&.pypi
      new(app, [rubygems && RubyGem.new(app, platform, rubygems), npm && Npm.new(app, platform, npm, log:), pypi && Wheel.new(app, platform, pypi)].compact)
    end

    # The +packages+ of +app+'s build.
    def initialize(app, packages)
      @app = app
      @packages = packages
    end

    # Raises Fledge::Error unless every package can be written, saying
    # what to write. It is for a build to ask before it compiles anything.
    def check
      return if @packages.empty?

      refuse_windowed
      @packages.each(&:check)
    end

    # Globs, relative to the output folder, that match the files of an
    # earlier build's packages of the same platform and version.
    def file_patterns
      @packages.flat_map(&:file_patterns)
    end

    # Writes every package beside the built app's +folder+, working in the
    # folder +work+, and returns their paths. +glibc+ is the oldest glibc
    # the app runs on, on Linux with glibc.
    def write(folder, work:, glibc: nil)
      @packages.flat_map { |package| package.write(folder, work:, glibc:) }
    end

    private def refuse_windowed
      windowed = @app.programs.find { |program| program.identity.windowed? } or return

      raise Error, "#{File.join(@app.root, Config::FILE)}: packages: #{windowed.name} is windowed, and a package installs a command " \
        "for a terminal. Ship a windowed app with installers, such as installers dmg nsis, and delete the packages node."
    end
  end
end
