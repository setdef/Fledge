# frozen_string_literal: true

module Fledge
  class Linkage
    class AnotherRubysFiles # :nodoc:
      # A Windows Ruby's DLL, such as x64-ucrt-ruby410.dll.
      RUBY_DLL = /\A[\w-]*-ruby\d+\.dll\z/i

      def initialize(binaries, elsewhere)
        @binaries = binaries
        @copies = binaries.keys.group_by { |path| name_of(path) }
        @elsewhere = Set.new(elsewhere.map(&:downcase))
      end

      def paths
        needing = @binaries.keys.select { |path| needs_another?(path) }
        unloadable = with_those_that_need(needing)
        unloadable.select { |path| needing.include?(path) || (@copies.fetch(name_of(path)) - unloadable).any? }
      end

      private def needs_another?(path)
        names_needed(path).any? { |name| name.match?(RUBY_DLL) && !@copies.key?(name) }
      end

      # +unloadable+, and every file that needs one of a name that only those
      # have, directly or through others.
      private def with_those_that_need(unloadable)
        more = (@binaries.keys - unloadable).select do |path|
          names_needed(path).any? { |name| @copies.key?(name) && (@copies.fetch(name) - unloadable).empty? }
        end
        more.empty? ? unloadable : with_those_that_need(unloadable + more)
      end

      # The names of the libraries that the file at +path+ needs, but for those
      # that are elsewhere.
      private def names_needed(path)
        @binaries.fetch(path).needed.map(&:downcase).reject { |name| @elsewhere.include?(name) }
      end

      private def name_of(path)
        File.basename(path).downcase
      end
    end
  end
end
