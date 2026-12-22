# frozen_string_literal: true

require_relative "../config"

module Fledge
  class Identity
    # What a gemspec gives an app's identity where <tt>fledge.kdl</tt>
    # says nothing: its summary as the description, and its homepage. A value that isn't of the
    # form <tt>fledge.kdl</tt> takes gives nothing, since a gemspec was
    # written for RubyGems, which takes more.
    #
    # Use it through Fledge::Identity.from.
    class GemspecDefaults
      # What a gemspec that bundle gem wrote holds until its author fills
      # it in, which RubyGems refuses to build.
      UNWRITTEN = /\A(?:TODO|FIXME)/

      # Reads +gemspec+, or nothing when it is +nil+.
      def initialize(gemspec)
        @gemspec = gemspec
      end

      # The summary on one line, or +nil+ for none.
      def description
        summary = @gemspec&.summary.to_s.split.join(" ")
        summary unless summary.empty? || summary.match?(UNWRITTEN)
      end

      # The homepage, when it is an http or https URL, or +nil+.
      def homepage
        url(@gemspec&.homepage)
      end

      private def url(value)
        value if value&.match?(Config::HOMEPAGE)
      end
    end
  end
end
