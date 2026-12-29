# frozen_string_literal: true

require "fileutils"
require_relative "../archive"
require_relative "../entry"
require_relative "../error"
require_relative "../ignored_files"
require_relative "record"

module Fledge
  class VendoredGems
    # The compiled gems a project keeps for one platform, a file for each in
    # <tt>vendor/fledge/PLATFORM</tt>, each file a Record.
    class Folder # :nodoc:
      # The project's folder of compiled gems.
      NAME = "vendor/fledge"

      # The files for +platform+ in the project at +root+.
      def initialize(root, platform)
        @root = root
        @platform = platform
      end

      # The folder, relative to the project.
      def to_s
        "#{NAME}/#{@platform}"
      end

      # What a message calls the file of +gem+: its path in the project.
      def name(gem)
        "#{self}/#{gem.name}-#{gem.version}#{Archive::TAR_GZ}"
      end

      # What a developer can do about a file that a build passed over.
      def advice
        "Run #{(@platform.to_s == 'ios') ? 'fledge ios vendor' : 'fledge vendor'} to compile it once for every build"
      end

      # The app that Fledge is in may still give the gem, so this doesn't say
      # that the build compiles it, which the compiler says when it does.
      def instead(_gem)
        "doesn't use it"
      end

      # Whether a file for +gem+ is there, whatever it holds.
      def has?(gem)
        File.file?(path(gem))
      end

      # The Record in the file of +gem+. Raises Record::Unusable for a file
      # that can't be used.
      def read(gem)
        Record.read(path(gem))
      end

      # Writes +record+ as the file of +gem+.
      def write(gem, record)
        file = path(gem)
        FileUtils.mkdir_p(File.dirname(file))
        record.write(file)
      end

      # The absolute path of the file of +gem+.
      def path(gem)
        File.join(@root, name(gem))
      end

      # The files in the folder, relative to the project, that are for none of
      # +gems+.
      def unused(gems)
        Dir.glob("#{self}/*#{Archive::TAR_GZ}", base: @root).sort - gems.map { |gem| name(gem) }
      end

      # Deletes the files that are for none of +gems+, and returns their paths.
      def prune(gems)
        check
        unused(gems).each { |file| File.delete(File.join(@root, file)) }
      end

      # What of the files of +gems+ git ignores, relative to the project, or
      # +nil+.
      def ignored(gems)
        return if gems.empty?

        ignored = IgnoredFiles.new(@root)
        gems.filter_map { |gem| ignored.holder(name(gem)) }.first
      end

      # Raises Fledge::Error when a link is on the way to the files, which
      # would have them written and deleted in another folder.
      def check
        link = Entry.link_at(@root, to_s) or return
        raise Error, "#{link} is a symbolic link, and fledge writes and deletes compiled gems only in the project's own folders. " \
          "Put a folder in its place, then run it again."
      end
    end
  end
end
