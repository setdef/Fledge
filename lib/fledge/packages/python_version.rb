# frozen_string_literal: true

module Fledge
  class Packages
    # An app's version as PyPI writes one (the Python Packaging User
    # Guide, "Version specifiers"), where a prerelease is +a+, +b+, +rc+,
    # or +dev+.
    module PythonVersion
      # The versions that have a form on PyPI, as Semantic Versioning and
      # RubyGems write them: the release's numbers, a prerelease, and a
      # post release or development release.
      FORM = /\A(\d+(?:\.\d+)*)(?:[.-]?(?:pre\.)?(alpha|beta|preview|pre|rc|a|b|c)\.?(\d*))?(?:[.-]?(post|dev)\.?(\d*))?\z/

      # PyPI's word for each word of a prerelease.
      PRERELEASES = { "alpha" => "a", "a" => "a", "beta" => "b", "b" => "b", "c" => "rc", "rc" => "rc", "pre" => "rc", "preview" => "rc" }.freeze

      # The form of +version+ on PyPI, or +nil+ when it has none.
      def self.of(version)
        release, pre, pre_number, after, after_number = FORM.match(version)&.captures
        return nil unless release

        [
          release.split(".").map(&:to_i).join("."),
          pre && "#{PRERELEASES.fetch(pre)}#{pre_number.to_i}",
          after && ".#{after}#{after_number.to_i}",
        ].join
      end
    end
  end
end
