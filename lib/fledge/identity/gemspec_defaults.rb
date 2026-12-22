# frozen_string_literal: true

require_relative "../config"
require_relative "../license_expression"

module Fledge
  class Identity
    # What a gemspec gives an app's identity where <tt>fledge.kdl</tt>
    # says nothing: its summary as the description, its homepage, its
    # licenses, and the links of its metadata. A value that isn't of the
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

      # The licenses as one SPDX expression, since RubyGems lists a gem's
      # licenses as alternatives, or +nil+ for none.
      def license
        licenses = @gemspec&.licenses.to_a.select { |license| LicenseExpression.valid?(license) && license != "Nonstandard" }
        one, *others = licenses
        return one if others.empty?

        licenses.map { |license| license.include?(" AND ") ? "(#{license})" : license }.join(" OR ")
      end

      # The Fledge::Config::Links of the metadata's addresses.
      def links
        metadata = @gemspec&.metadata.to_h # : Hash[String, String]
        Config::Links.new(source: url(metadata["source_code_uri"]), changelog: url(metadata["changelog_uri"]), issues: url(metadata["bug_tracker_uri"]))
      end

      private def url(value)
        value if value&.match?(Config::HOMEPAGE)
      end
    end
  end
end
