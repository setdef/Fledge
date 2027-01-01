# frozen_string_literal: true

module Fledge
  class Linkage
    class AnotherRubysFiles # :nodoc:
      # A Windows Ruby's DLL, such as x64-ucrt-ruby410.dll.
      RUBY_DLL = /\A[\w-]*-ruby\d+\.dll\z/i

      def initialize(binaries, elsewhere)
        @binaries = binaries
        @held = Set.new([*elsewhere, *binaries.keys.map { |path| File.basename(path) }].map(&:downcase))
      end

      def paths
        @binaries.keys.select { |path| needs_another?(path) }
      end

      private def needs_another?(path)
        @binaries.fetch(path).needed.any? { |library| library.match?(RUBY_DLL) && !@held.include?(library.downcase) }
      end
    end
  end
end
