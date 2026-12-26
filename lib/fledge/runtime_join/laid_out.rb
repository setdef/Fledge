# frozen_string_literal: true

require "fileutils"
require_relative "misfit"

module Fledge
  class RuntimeJoin
    # A kit and a ruby laid out as one runtime, in a folder: its files, and
    # what the two archives' headers say of each path, since a disk may keep
    # neither a link nor a mode.
    class LaidOut # :nodoc:
      # RubyGems, which every standard library has, by which its folder is
      # known.
      RUBYGEMS = %r{(?:\A|/)lib/ruby/([^/]+)/rubygems\.rb\z}

      # +stage+ is the folder. +held+ is what the ruby's archive has, and
      # +added+ the kit's, each entry by its path here.
      def initialize(stage, held:, added:)
        @stage = stage
        @held = held
        @added = added
      end

      # What the runtime has, by its path.
      def entries
        @held.merge(@added)
      end

      # The name of the folder that has the ruby's standard library, in each
      # lib/ruby of the runtime.
      def library
        @library ||= begin
          found = @held.keys.filter_map { |path| path[RUBYGEMS, 1] }.uniq
          raise Misfit, "it holds no one Ruby library (#{found.join(', ')})" unless found.size == 1

          found.first.to_s
        end
      end

      # Moves what the kit has in lib/ruby/+from+ to where the ruby's
      # standard library is.
      def move_library(from)
        return if from == library

        Dir.glob("**/lib/ruby/#{from}", base: @stage).each do |folder|
          kits = File.join(@stage, folder)
          FileUtils.cp_r("#{kits}/.", File.join(File.dirname(kits), library))
          FileUtils.rm_r(kits)
        end
        @added = @added.transform_keys { |path| path.sub(%r{((?:\A|/)lib/ruby/)#{Regexp.escape(from)}(?=/|\z)}) { "#{Regexp.last_match(1)}#{library}" } }
      end

      # Where the links from +path+ end. A path the archives lack, such as
      # that of a library in an AAR, is as given.
      def followed(path)
        found = path
        entries.size.times do
          entry = entries[found]
          return found unless entry && entry.type == :symlink

          found = Pathname.new(File.join(File.dirname(found), entry.link)).cleanpath.to_s
        end
        raise Misfit, "its #{path} is a link that leads to itself"
      end

      # Whether +folder+, a path that ends in a slash, has a file.
      def files_in?(folder)
        entries.any? { |path, entry| path.start_with?(folder) && entry.type != :directory }
      end

      # The text of the file at +path+, or +nil+ when there is none.
      def text(path)
        file = File.join(@stage, path)
        File.binread(file).force_encoding(Encoding::UTF_8) if File.file?(file)
      end

      def write(path, text)
        File.binwrite(File.join(@stage, path), text)
      end
    end
  end
end
