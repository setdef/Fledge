# frozen_string_literal: true

module Fledge
  class Packages
    # An app's version as npm writes one (Semantic Versioning 2.0.0): three
    # numbers, and a prerelease after a hyphen.
    module NpmVersion
      # The versions that have a form on npm, as Semantic Versioning and
      # RubyGems write them: up to three numbers, and a prerelease after
      # "-", after ".pre.", or from a part that begins with a letter.
      FORM = /\A(\d+(?:\.\d+){0,2})(?:(?:-|\.pre\.|\.(?=[A-Za-z]))([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?\z/

      # The form of +version+ on npm, or +nil+ when it has none. npm reads
      # no build metadata.
      def self.of(version)
        release, prerelease = FORM.match(version)&.captures
        return nil unless release

        numbers = release.split(".").map(&:to_i)
        numbers << 0 while numbers.size < 3
        parts = prerelease.to_s.split(".").map { |part| part.match?(/\A\d+\z/) ? part.to_i : part }
        [numbers.join("."), *(parts.join(".") unless parts.empty?)].join("-")
      end
    end
  end
end
