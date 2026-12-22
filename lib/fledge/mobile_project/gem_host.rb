# frozen_string_literal: true

require_relative "../error"
require_relative "host"

module Fledge
  class MobileProject
    # A phone's host that one of the app's gems carries, which
    # <tt>fledge.kdl</tt>'s +host+ names with <tt>gem=</tt>: a framework
    # ships its <tt>main.m</tt> or Activity in its gem, and the project
    # takes it from the version Gemfile.lock locks, with no copy of its
    # own to keep current.
    #
    # It is a MobileProject::Host whose folder is in the gem, as gem
    # install unpacks it, or in the gem's checkout or folder
    # (GemPackage#on_disk). The gem is somebody else's, so no link in it
    # may bring a file from elsewhere on this computer into the app:
    # #check refuses a host that a link leads out of the gem, and a link
    # in the host that leads out of the host. One that stays in it, as a
    # framework for macOS has, is copied as a link. The gem ships in the
    # app whole, its host with it, as any gem does (#left_out).
    #
    # Use it through Host.for.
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
    #   #       host "phone/ios" gem="cool_views"
    #   #   }
    #   ios = Fledge::MobilePlatform.find("ios")
    #   host = Fledge::MobileProject::Host.for(app, ios, gems:, work: Dir.mktmpdir)
    #   host.name                             # => "cool_views's phone/ios"
    #   host.place("/path/to/dist/Hello-ios") # => ["Host/main.m", "project.yml"]
    #--
    # SPDX-SnippetEnd
    #++
    class GemHost < Host
      # The host +app+'s <tt>fledge.kdl</tt> puts at +path+ in the gem
      # +name+, one of +gems+, the Fledge::AppGems of the app once it has
      # the gems for +phone+, or +nil+ for an app with no Gemfile. Unpacks
      # the gem into a folder of its own in +work+ when its files are in no
      # folder yet. Raises Fledge::Error when the app gets no such gem.
      def self.in(name, app:, phone:, path:, gems:, work:)
        package = gems&.package(name) or
          raise Error, "#{File.join(app.root, Config::FILE)}: #{phone}'s host is in the gem #{name}, which is not a gem the app gets " \
            "from its lockfile for #{phone}. Add #{name} to the Gemfile and run fledge bundle lock, or correct the name after gem=, then " \
            "build again."

        new(app:, phone:, path:, spec: package.spec, root: package.on_disk(File.join(work.to_s, "host-gem")))
      end

      # Creates the host.
      #
      # [app] The Fledge::App whose host it is.
      # [phone] The Fledge::MobilePlatform whose project it changes.
      # [path] The folder, relative to the gem's.
      # [spec] The gem's Gem::Specification.
      # [root] The gem's folder on this computer.
      def initialize(app:, phone:, path:, spec:, root:)
        super(app:, phone:, path:)
        @spec = spec
        @root = root
      end

      # What a message calls the host: its folder, and whose it is.
      def name
        "#{@spec.name}'s #{super}"
      end

      # No folder of the project: the host's files are the gem's, which
      # ships all of its own.
      def left_out
        []
      end

      # Checks the host as any host is checked, and raises Fledge::Error
      # for anything at ROOT, the folder of the app's program, gems, and
      # Ruby, which a gem must not change, and for a link in it that leads
      # out of it, or nowhere.
      def check(included)
        super
        taken = Dir.children(folder).select { |entry| entry.casecmp?(ROOT) }.sort
        unless taken.empty?
          raise Error, "#{taken.map { |entry| "#{name}/#{entry}" }.join(', ')}: a gem's host must hold nothing at #{ROOT} or under it, " \
            "which is the app's program, its gems, and Ruby, so that the app's Ruby is the one bundle exec gives it. Take it out of " \
            "the host, or copy the host into the project and name the copy without gem=."
        end

        astray = links.reject { |path| stays?(path) }
        return if astray.empty?

        raise Error, "#{astray.map { |path| "#{name}/#{path}" }.join(', ')}: a link in a gem's host must lead, by a relative path, to a " \
          "file or folder of the host, which is all fledge copies into the project. Put what the link leads to in its place, in the " \
          "gem, or in a copy of its host in the project, which host can name without gem=."
      end

      private def root
        @root
      end

      private def holder
        "#{@spec.name} #{@spec.version}"
      end

      private def links
        Dir.glob("**/*", File::FNM_DOTMATCH, base: folder).select { |path| File.symlink?(File.join(folder, path)) }.sort
      end

      # Whether the link at +path+ leads to a file or folder of the host,
      # both as it is written, which is how it will be read in the
      # project, and once each link on the way is followed.
      private def stays?(path)
        full = File.join(folder, path)
        target = Pathname(File.dirname(path)).join(File.readlink(full)).cleanpath
        return false if target.absolute? || target.each_filename.first == ".."

        File.realpath(full).start_with?(File.join(File.realpath(folder), ""))
      rescue Errno::ENOENT, Errno::ELOOP
        false
      end
    end
  end
end
