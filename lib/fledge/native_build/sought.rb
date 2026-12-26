# frozen_string_literal: true

module Fledge
  class NativeBuild
    # The libraries that a gem's extconf.rb looked for as it was compiled for
    # another platform, from the +lines+ that TargetRuby's code wrote, and what
    # is said of those it didn't find.
    #
    # A build on the target may find more: whatever its developer installed
    # there. This computer's libraries can't stand in for them, so a build
    # for another platform finds only what the target's runtime and its
    # compiler have, and a gem that can do without a library compiles
    # without it and says nothing. So Fledge does.
    class Sought # :nodoc:
      def initialize(lines)
        @missed = named("missed", lines) - named("found", lines)
      end

      # The warnings about +gem+, which compiled for +platform+.
      def warnings(gem, platform)
        return [] if @missed.empty?

        said = "#{gem} was compiled for #{platform} without #{names}, which its extconf.rb looked for and didn't find. A build on #{platform} " \
          "finds a library that is installed there. If the app needs what the gem does with one, lock a build of the gem for #{platform}, or " \
          "build the app there."
        [said]
      end

      # What to say after a gem that failed to compile for +platform+.
      def advice(platform)
        return [] if @missed.empty?

        said = "Its extconf.rb looked for #{names} and didn't find #{(@missed.size == 1) ? 'it' : 'them'}. fledge gives a gem compiled for " \
          "#{platform} no library of this computer's, which couldn't load there."
        [said]
      end

      private def named(answer, lines)
        lines.filter_map { |line| line[/\A#{answer} (.+)/, 1] }.uniq
      end

      private def names
        *most, last = @missed
        most.empty? ? last.to_s : "#{most.join(', ')} and #{last}"
      end
    end
  end
end
