# frozen_string_literal: true

module Fledge
  # Which of an app's gems another needs: a build may require the code of
  # any of them, since RubyGems installs them all first.
  module GemDependencies # :nodoc:
    # The packages among +packages+ (by gem) of the gems called +names+ and
    # of those they depend on when they run, at any depth, in the order they
    # are reached. Given a block, asks it for the gem and package of each
    # name that +packages+ lacks, which it answers with +nil+ when there is
    # none.
    def self.of(names, packages)
      by_name = packages.keys.to_h { |gem| [gem.name, gem] }
      found = {} # : Hash[locked_gem, package]
      waiting = names.dup
      seen = Set.new # : Set[String]
      until waiting.empty?
        name = waiting.shift.to_s
        next unless seen.add?(name)

        gem = by_name[name]
        gem, package = gem ? [gem, packages.fetch(gem)] : (yield(name) if block_given?)
        next if gem.nil? || package.nil?

        found[gem] = package
        waiting.concat(package.spec.runtime_dependencies.map(&:name))
      end
      found
    end
  end
end
