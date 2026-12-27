# frozen_string_literal: true

require_relative "../platform"

module Fledge
  class Config
    # The +platforms+ node in the braces of another, such as +npm+: every
    # platform that the developer publishes the app for.
    module PublishedPlatforms # :nodoc:
      # A platform Fledge has runtimes for.
      NAME = /\A(?:#{Fledge::Platform::NAMES.join('|')})\z/

      # The names of the platforms that the +node+ lists, each once. +example+
      # is what to write, in a message about a node that lists none.
      def self.from(node, example)
        platforms = node.children.matching("platforms", NAME, "platforms arm64-darwin x86_64-linux", "a platform: #{Fledge::Platform::NAMES.join(', ')}")
        return platforms unless platforms.nil? || platforms.empty?

        node.refuse("lists no platforms; list every platform you publish, such as #{example}")
      end
    end
  end
end
