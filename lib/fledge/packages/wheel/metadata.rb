# frozen_string_literal: true

require_relative "../package"

module Fledge
  class Packages
    class Wheel < Package
      # A wheel's METADATA file (the Python Packaging User Guide, "Core
      # metadata"), which PyPI writes the package's page from.
      class Metadata
        # The metadata of the package +name+ at +version+, of the app whose
        # identity is +identity+, with the text of its page, +readme+, or
        # +nil+ for none.
        def initialize(name:, version:, identity:, readme:)
          @name = name
          @version = version
          @identity = identity
          @readme = readme
        end

        # The file's text.
        def to_s
          lines = fields.filter_map { |field, value| "#{field}: #{one_line(value)}\n" if value }
          page = @readme && "Description-Content-Type: text/markdown\n\n#{@readme}"
          [*lines, page].join
        end

        private def fields
          [
            ["Metadata-Version", "2.4"],
            ["Name", @name],
            ["Version", @version],
            ["Summary", @identity.description],
            ["Author", @identity.publisher],
            ["License-Expression", @identity.license],
            *urls,
          ]
        end

        private def urls
          links = @identity.links
          { "Homepage" => @identity.homepage, "Source" => links.source, "Changelog" => links.changelog, "Issues" => links.issues }
            .compact.map { |label, url| ["Project-URL", "#{label}, #{url}"] }
        end

        # A line break in a value would start another field.
        private def one_line(value)
          value.gsub(/\s+/, " ").strip
        end
      end
    end
  end
end
