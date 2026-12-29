# frozen_string_literal: true

module Fledge
  class AppAround
    # Takes a Fledge::GitCheckout's place: it gives the checkouts that an app
    # has, and fetches the rest, so that a gem that the app has needs neither
    # git nor its repository.
    class Checkouts # :nodoc:
      # Those of +app+, an AppAround, and of +git+, a Fledge::GitCheckout.
      # +compiled+ is whether the build can use what was compiled for the app.
      def initialize(app, git, compiled:)
        @app = app
        @git = git
        @compiled = compiled
        @found = {} # : Hash[GitGem, String]
      end

      # The folder that has the repository of +gem+ at its revision
      # (GitCheckout#checkout).
      def checkout(gem)
        @found[gem] ||= @app.checkout(gem, compiled: @compiled) || @git.checkout(gem)
      end
    end
  end
end
