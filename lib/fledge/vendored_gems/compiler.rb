# frozen_string_literal: true

module Fledge
  class VendoredGems
    # Takes a Fledge::NativeBuild's place on a Mac: it hands out the gems a
    # project keeps compiled, and has the rest compiled.
    class Compiler # :nodoc:
      # What this compiled, by gem: empty before #call.
      attr_reader :fresh

      # Takes the gems of +kept+, a Desktop, and the others from +native+, a
      # Fledge::NativeBuild.
      def initialize(kept, native)
        @kept = kept
        @native = native
        @fresh = {} # : Hash[locked_gem, CompiledGem]
      end

      # The Fledge::Platform it compiles for.
      def platform
        @native.platform
      end

      # +packages+ with each that has an extension compiled, as
      # Fledge::NativeBuild#call gives them.
      def call(packages, build_args:)
        kept = @kept.compiled(packages, build_args:)
        only = packages.select { |_, package| package.extensions? }.keys - kept.keys
        built = @native.call(packages, build_args:, only:)
        @fresh = built.slice(*only)
        built.merge(kept)
      end
    end
  end
end
