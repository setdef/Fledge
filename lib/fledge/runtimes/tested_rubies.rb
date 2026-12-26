# frozen_string_literal: true

module Fledge
  class Runtimes
    # An archive of Outfit's on this computer: the +ruby+ it is, a
    # Fledge::RuntimeJoin::Ruby, and its +path+. +mark+ tells a runtime made
    # with it from every other of the same kit, by the ruby and by what the
    # runtime was checked for; it is nil for the kit's own ruby.
    class Found < Data.define(:ruby, :path, :mark) # :nodoc:
    end

    # The ruby that each kit was tested with, from +source+, a Folder or a
    # Release: what a project that chooses none is built on.
    class TestedRubies # :nodoc:
      def initialize(source)
        @source = source
      end

      # Which archive of Outfit's +kit+ is joined with for a platform.
      def ruby(kit, _platform)
        kit.ruby
      end

      # That archive, Found, downloaded when this computer lacks it.
      def archive(kit, _platform)
        Found.new(ruby: kit.ruby, path: @source.outfit(kit), mark: nil)
      end

      # #archive when this computer has it, and can check it without the
      # network, or +nil+.
      def at_hand(kit, _platform)
        @source.outfit_at_hand(kit)&.then { |path| Found.new(ruby: kit.ruby, path:, mark: nil) }
      end

      # Checks nothing: Fledge's CI tested the kit on this ruby whole.
      def check(_kit, _platform, _stage)
      end
    end
  end
end
