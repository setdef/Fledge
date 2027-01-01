# frozen_string_literal: true

require "digest"

module Fledge
  class Nsis
    class Contents # :nodoc:
      def initialize(folder)
        @folder = folder
      end

      def files
        entries.last
      end

      def folders
        entries.first
      end

      def size
        files.sum { |path| size_of(path) }
      end

      # Reads only the files that another of the same size may equal.
      def distinct_size
        files.group_by { |path| size_of(path) }.sum do |size, paths|
          size * (paths.one? ? 1 : paths.uniq { |path| Digest::SHA256.file(full(path)).digest }.size)
        end
      end

      def size_of(path)
        File.size(full(path))
      end

      private def entries
        @entries ||= begin
          paths = Dir.glob("**/*", File::FNM_DOTMATCH, base: @folder).reject { |path| File.basename(path) == "." }
          paths.sort.partition { |path| File.directory?(full(path)) }
        end
      end

      private def full(path)
        File.join(@folder, path)
      end
    end
  end
end
