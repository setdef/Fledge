# frozen_string_literal: true

require_relative "tested_rubies"

module Fledge
  class Runtimes
    # The rubies of the release of Outfit's that a project chose
    # (Fledge::ChosenRuby), from +source+, a Folder or a Release, or the
    # +tested+ ones where the choice is their release. A mirror, a folder of
    # runtimes, and the cache keep what is of the release in a subfolder
    # named for it, since each of Outfit's releases gives its files the same
    # names.
    class ChosenRubies # :nodoc:
      # +sums+ is the release's Sums, and +opt_in+ says whether the runtimes
      # are the opt-in ones.
      def initialize(chosen, source:, sums:, opt_in:, tested: TestedRubies.new(source))
        @chosen = chosen
        @source = source
        @sums = sums
        @opt_in = opt_in
        @tested = tested
      end

      def ruby(kit, platform)
        @chosen.ruby(platform, kit.ruby) { @sums.listed }
      end

      def archive(kit, platform)
        ruby = ruby(kit, platform)
        return @tested.archive(kit, platform) if ruby == kit.ruby

        found(ruby, platform, @source.chosen(ruby, @chosen.choice.folder))
      end

      def at_hand(kit, platform)
        ruby = @chosen.ruby(platform, kit.ruby) { @sums.kept || (return nil) }
        return @tested.at_hand(kit, platform) if ruby == kit.ruby

        @source.chosen_at_hand(ruby, @chosen.choice.folder)&.then { |path| found(ruby, platform, path) }
      end

      # Raises Fledge::Error unless apps may be built on the runtime for
      # +platform+ that is laid out in +stage+, of +kit+ and its ruby here.
      def check(kit, platform, stage)
        ruby = ruby(kit, platform)
        @chosen.check(ruby, platform, stage, opt_in: @opt_in) unless ruby == kit.ruby
      end

      private def found(ruby, platform, path)
        Found.new(ruby:, path:, mark: @chosen.mark(ruby, platform, opt_in: @opt_in))
      end
    end
  end
end
