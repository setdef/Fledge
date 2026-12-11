# frozen_string_literal: true

require "fileutils"
require_relative "../config"
require_relative "../error"

module Fledge
  class MobileProject
    # The files an app has for a phone's project in place of Fledge's, in
    # the folder <tt>fledge.kdl</tt>'s +host+ names (Config::Phone): the
    # hand-written half of Vlissides' Generation Gap, laid over the
    # project Fledge generates. The folder is the project's own, unless
    # +host+ names a gem, whose folder is then a MobileProject::GemHost.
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
      # Fledge::MobilePlatform, or +nil+ for none. For a host in a gem,
      # +gems+ is the Fledge::AppGems that has found the app's gems for
      # +phone+, or +nil+ for an app with no Gemfile, and +work+ a folder
      # to unpack the gem in (GemHost.in).
      def self.for(app, phone, gems: nil, work: nil)
        config = app.config
        said = { "ios" => config.ios, "android" => config.android }.fetch(phone.name)
        path = said&.host or return nil
        gem = said&.host_gem
        gem ? GemHost.in(gem, app:, phone:, path:, gems:, work:) : new(app:, phone:, path:)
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
        File.join(root, @path)
      end

      # The folders to leave out of the app's copy of the project: the
      # host's, which is for the phone's project alone.
      def left_out
        [folder]
      end

      # Whether the host has a file, folder, or link at +path+, relative to
      # its folder.
      def holds?(path)
        full = File.join(folder, path)
        File.symlink?(full) || File.exist?(full)
      end

      # Raises Fledge::Error when the host is not a folder, or a link leads
      # it out of the project, or it holds one of +included+, the files of
      # Fledge's part of the project, whose copy would go stale as
      # Fledge's runtime changes.
      def check(included)
        raise Error, "#{File.join(@app.root, Config::FILE)}: #{@phone}'s host, #{@path}, is not a folder in #{holder}" unless inside?

        held = included.select { |path| holds?(path) }
        return if held.empty?

        raise Error, "#{held.map { |file| "#{name}/#{file}" }.join(', ')}: a host must not replace #{held.join(', ')}, which fledge " \
          "writes into every project for the project's other files to include. Remove it from #{name}, and add to it from the " \
          "host's other files instead."
      end

      # Copies the host's files over +project+, the folder of the project
      # Fledge wrote: each file, folder, or link replaces whatever Fledge has
      # at its path, whatever either is, or joins the project; a folder
      # over a folder of Fledge's adds to it. Returns the paths of what it
      # replaced, in order.
      def place(project)
        replaced = [] # : Array[String]
        lay(folder, project, "", replaced)
        replaced.sort
      end

      # The folder the host's is in, and what a message calls it.
      private def root
        @app.root
      end

      private def holder
        "the project"
      end

      private def inside?
        File.directory?(folder) && File.realpath(folder).start_with?(File.join(File.realpath(root), ""))
      end

      # Copies what is in +from+ into +onto+, which is at +relative+ in the
      # project, and adds to +replaced+ the path of each thing of Fledge's
      # that one of them took the place of. A link is copied as a link, and
      # nothing is written through one of Fledge's.
      private def lay(from, onto, relative, replaced)
        Dir.children(from).each do |name|
          source = File.join(from, name)
          target = File.join(onto, name)
          path = relative.empty? ? name : File.join(relative, name)
          descend = File.directory?(source) && !File.symlink?(source)
          if File.symlink?(target) || (File.exist?(target) && !(descend && File.directory?(target)))
            replaced << path
            FileUtils.rm_rf(target)
          end
          if descend
            FileUtils.mkdir_p(target)
            lay(source, target, path, replaced)
          else
            FileUtils.copy_entry(source, target)
          end
        end
      end
    end
  end
end
