# frozen_string_literal: true

require_relative "../ruby_choice"

module Fledge
  class Config
    # The project's +ruby+ node: the release of Outfit's rubies that its
    # apps are built on, in place of the one its Fledge was tested with.
    module Ruby # :nodoc:
      # A choice in an example, whose release exists.
      EXAMPLE = RubyChoice.new(repository: RubyChoice::REPOSITORIES.first, release: "1.0.2")

      # The Fledge::RubyChoice of the +ruby+ +node+, or +nil+ without one.
      def self.from(node)
        return nil if node.nil?

        value = node.text(EXAMPLE.node, properties: %w[release])
        unless RubyChoice::REPOSITORIES.include?(value)
          node.refuse("takes one of Outfit's repositories, #{RubyChoice::REPOSITORIES.join(' or ')}, as in #{EXAMPLE.node}, not #{value.inspect}")
        end

        example = RubyChoice.new(repository: value, release: EXAMPLE.release)
        choice(value, node.text_property("release", example.node), example, node)
      end

      private_class_method def self.choice(repository, release, example, node)
        node.refuse("needs release=, the number of a release that #{example.releases} lists, as in #{example.node}") unless release
        return RubyChoice.new(repository:, release:) if release.match?(RubyChoice::RELEASE)

        number = release[/\d+\.\d+\.\d+/]
        line = number ? RubyChoice.new(repository:, release: number) : example
        node.refuse("release= must be a release's number alone, one that #{example.releases} lists, as in #{line.node}, not #{release.inspect}")
      end
    end
  end
end
