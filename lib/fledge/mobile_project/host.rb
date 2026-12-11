# frozen_string_literal: true

require "fileutils"
require_relative "../config"
require_relative "../error"

module Fledge
  class MobileProject
    # The project's own files for a phone's project, which
    # <tt>fledge.kdl</tt>'s +host+ names (Config::Phone): the hand-written
    # half of Vlissides' Generation Gap, laid over the project Fledge
    # generates.
    #
    # A framework that starts the app its own way needs its own
    # <tt>main.m</tt> or Activity in place of Fledge's, and Fledge writes
    # the project afresh on every build. This class finds the folder of
    # those files, refuses one that is not in the project or that holds a
    # file only Fledge may write (#check), and copies it over the
    # generated project (#place), saying which files it replaced. It
    # gives messages the host's name, and which files are the host's, so
    # that a refusal names the file the developer can change.
    #
    # Use it through Host.for, and give it to Fledge::MobileProject.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl:
    #   #   ios {
    #   #       host "host/ios"
    #   #   }
    #   host = Fledge::MobileProject::Host.for(app, Fledge::MobilePlatform.find("ios"))
    #   host.name                             # => "host/ios"
    #   host.check(["fledge-spec.yml"])
    #   host.place("/path/to/dist/Hello-ios") # => ["Host/main.m", "project.yml"]
    #--
    # SPDX-SnippetEnd
    #++
    class Host
      # The host +app+'s <tt>fledge.kdl</tt> names for +phone+, a
      # Fledge::MobilePlatform, or +nil+ for none.
      def self.for(app, phone)
        config = app.config
        path = { "ios" => config.ios, "android" => config.android }.fetch(phone.name)&.host
        new(app:, phone:, path:) if path
      end

      # Creates the host.
      #
      # [app] The Fledge::App whose host it is.
      # [phone] The Fledge::MobilePlatform whose project it changes.
      # [path] The folder, relative to the project's root.
      def initialize(app:, phone:, path:)
        @app = app
        @phone = phone
        @path = path
      end

      # What a message calls the host: its folder, as <tt>fledge.kdl</tt>
      # gives it.
      def name
        @path
      end

      # The host's folder, as an absolute path.
      def folder
        File.join(@app.root, @path)
      end

      # Whether the host has the file +path+, relative to its folder.
      def holds?(path)
        File.file?(File.join(folder, path))
      end

      # Raises Fledge::Error when the host is not a folder, or leads out of
      # the project through a link, or holds one of +included+, the files
      # of Fledge's part of the project, whose copy would go stale as
      # Fledge's runtime changes.
      def check(included)
        raise Error, "#{File.join(@app.root, Config::FILE)}: #{@phone}'s host, #{@path}, is not a folder in the project" unless inside?

        held = included.select { |path| holds?(path) }
        return if held.empty?

        raise Error, "#{held.map { |file| "#{name}/#{file}" }.join(', ')}: a host must not replace #{held.join(', ')}, which fledge " \
          "writes into every project for the project's other files to include. Remove it from #{name}, and add to it from the " \
          "host's other files instead."
      end

      # Copies the host's files over +project+, the folder of the project
      # Fledge wrote: each replaces Fledge's file at its path, or joins the
      # project. Returns the paths of the files it replaced, in order.
      def place(project)
        replaced = files.select { |path| File.exist?(File.join(project, path)) }
        FileUtils.cp_r(File.join(folder, "."), project)
        replaced
      end

      private def inside?
        File.directory?(folder) && File.realpath(folder).start_with?(File.join(File.realpath(@app.root), ""))
      end

      # The host's files, by path relative to its folder.
      private def files
        Dir.glob("**/*", File::FNM_DOTMATCH, base: folder).select { |path| holds?(path) }.sort
      end
    end
  end
end
