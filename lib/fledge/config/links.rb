# frozen_string_literal: true

require_relative "../error"

module Fledge
  class Config
    # The +links+ node of <tt>fledge.kdl</tt>: the addresses a package's
    # page links to besides +homepage+, each an http or https URL or
    # +nil+. Use it through Fledge::Config#links.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl: links { source "https://github.com/example/alibi" }
    #   Fledge::Config.load("path/to/project").links.source
    #   # => "https://github.com/example/alibi"
    #--
    # SPDX-SnippetEnd
    #++
    class Links < Data.define(:source, :changelog, :issues)
      ##
      # :attr_reader: source
      # Where the source code is, or +nil+.

      ##
      # :attr_reader: changelog
      # Where the changes are listed, or +nil+.

      ##
      # :attr_reader: issues
      # Where to report a bug, or +nil+.

      # The nodes the braces of +links+ take.
      NODES = %w[source changelog issues].freeze

      # Links with none given.
      def self.none
        new(source: nil, changelog: nil, issues: nil)
      end

      # The Links that the +links+ +node+ says, or +nil+ with no node.
      def self.from(node)
        return nil if node.nil?

        nodes = node.only(children: NODES).block('links { source "https://example.com/source" }')
        new(source: url_of(nodes, "source"), changelog: url_of(nodes, "changelog"), issues: url_of(nodes, "issues"))
      end

      private_class_method def self.url_of(nodes, name) # :nodoc:
        example = "#{name} \"https://example.com/#{name}\""
        node = nodes.one(name) or return nil
        Config.url(node.text(example), node, "https://example.com/#{name}")
      end

      # These links, with each one that is missing taken from +fallback+.
      def or(fallback)
        Links.new(source: source || fallback.source, changelog: changelog || fallback.changelog, issues: issues || fallback.issues)
      end
    end
  end
end
