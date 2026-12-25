# frozen_string_literal: true

require_relative "../signing"

module Fledge
  class CrossBuild
    # What a build on another computer can't do for an app of a
    # platform's system, and what to do then: a subclass for each system
    # answers what differs.
    class Target # :nodoc:
      attr_reader :platform

      # The Target of +platform+'s system, for a build on the computer of
      # the platform +host+.
      def self.for(platform, host:)
        case platform.os
        when "windows" then Windows.new(platform, host:)
        when "darwin" then Mac.new(platform, host:)
        else Linux.new(platform, host:)
        end
      end

      def initialize(platform, host:)
        @platform = platform
        @host = host
      end

      # What a refusal calls a computer of the platform.
      def computer
        "an #{platform} computer"
      end

      # Why +app+, a Fledge::App, can't be built on the host, or +nil+.
      def app_problem(app)
        nil
      end

      # Why +config+, the app's Fledge::Config, can't be built, or +nil+.
      def config_problem(config)
        nil
      end

      # Why the gem in +package+ can't be in the app, or +nil+.
      def package_problem(package)
        "has an extension to compile, and fledge build compiles only for the computer it runs on." if package.extensions?
      end

      # What to do about gems that have a #package_problem.
      def remedy
        "Lock a build of each for #{platform} if it publishes one (fledge bundle lock --add-platform #{platform}), " \
          "or build the app on #{computer}."
      end
    end
  end
end

require_relative "linux"
require_relative "mac"
require_relative "windows"
