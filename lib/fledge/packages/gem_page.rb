# frozen_string_literal: true

require "rubygems"

module Fledge
  class Packages
    # What each gem of an app says of the app: the gem's name, the version,
    # and what a gem server shows on the gem's page.
    class GemPage
      # The page of the gem +name+ of an app with +identity+.
      def initialize(name, identity)
        @name = name
        @identity = identity
      end

      # A new specification with what the page says, for the caller to
      # complete.
      def specification
        Gem::Specification.new do |spec|
          spec.name = @name
          spec.version = @identity.version
          spec.summary = @identity.description
          spec.description = @identity.long_description || @identity.description
          spec.author = @identity.publisher
          spec.homepage = @identity.homepage
          spec.licenses = licenses
          spec.metadata = metadata
        end
      end

      # A gem's licenses are alternatives, so an expression that is one of
      # several is listed as them.
      private def licenses
        license = @identity.license or return []
        license.include?("(") ? [license] : license.split(" OR ")
      end

      private def metadata
        links = @identity.links
        { "source_code_uri" => links.source, "changelog_uri" => links.changelog, "bug_tracker_uri" => links.issues }.compact
      end
    end
  end
end
