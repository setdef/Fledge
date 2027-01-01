# frozen_string_literal: true

require_relative "../packages/placeholder"

module Fledge
  class AppGems
    class WholeApps # :nodoc:
      def initialize(packages, app:, &dependents)
        @packages = packages
        @app = app
        @dependents = dependents
      end

      def warnings
        @packages.filter_map { |gem, package| warning(gem, @dependents.call(gem.name)) if Packages::Placeholder.in?(package) }
      end

      private def warning(gem, dependents)
        name = gem.name
        "#{gem} holds a whole app, with a Ruby, and #{@app} will have all of it.#{brought(dependents)} " \
          "A require of #{name}'s library stops with a LoadError. " \
          "If #{[@app, *dependents].join(' or ')} needs the library, use the gem that #{name}'s project publishes it as, under another name, if there is one. " \
          "If #{@app} doesn't run #{name}'s commands, move #{name} to a Gemfile group that doesn't ship.#{condition(name, dependents)}"
      end

      private def brought(dependents)
        " #{dependents.join(' and ')} #{(dependents.size == 1) ? 'depends' : 'depend'} on it." unless dependents.empty?
      end

      private def condition(name, dependents)
        " #{name} still ships for as long as #{dependents.join(' or ')} ships and depends on it." unless dependents.empty?
      end
    end
  end
end
