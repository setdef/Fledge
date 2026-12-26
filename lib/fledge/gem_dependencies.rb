# frozen_string_literal: true

module Fledge
  # Which of an app's gems another needs: a build may require the code of
  # any of them, since RubyGems installs them all first.
  module GemDependencies # :nodoc:
    # The packages among +packages+ (by gem) of the gems called +names+ and
    # of those they depend on when they run, at any depth, in the order they
    # are reached.
    def self.of(names, packages)
      by_name = packages.keys.to_h { |gem| [gem.name, gem] }
      found = {} # : Hash[locked_gem, package]
      waiting = names.dup
      until waiting.empty?
        gem = by_name[waiting.shift.to_s]
        next if gem.nil? || found.key?(gem)

        found[gem] = packages.fetch(gem)
        waiting.concat(found.fetch(gem).spec.runtime_dependencies.map(&:name))
      end
      found
    end
  end
end
