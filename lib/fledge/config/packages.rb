# frozen_string_literal: true

require_relative "../error"
require_relative "npm_package"

module Fledge
  class Config
    # The +packages+ node of <tt>fledge.kdl</tt>: the package managers a
    # build writes a package for, each by the name the app has there. Use
    # it through Fledge::Config#packages.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl: packages { rubygems "alibi" }
    #   Fledge::Config.load("path/to/project").packages.rubygems # => "alibi"
    #--
    # SPDX-SnippetEnd
    #++
    class Packages < Data.define(:rubygems, :npm, :pypi)
      ##
      # :attr_reader: rubygems
      # The name of the gem to write, or +nil+ for no gem.

      ##
      # :attr_reader: npm
      # The NpmPackage to write, or +nil+ for none.

      ##
      # :attr_reader: pypi
      # The name on PyPI of the wheel to write, or +nil+ for no wheel.

      # The nodes the braces of +packages+ take.
      NODES = %w[rubygems npm pypi].freeze

      # RubyGems' rule for a name (Gem::SpecificationPolicy): letters,
      # digits, ".", "-", and "_", at least one letter, and no punctuation
      # first.
      GEM_NAME = /\A(?=.*[A-Za-z])[A-Za-z0-9][A-Za-z0-9._-]*\z/

      # PyPI's rule for a name (the Python Packaging User Guide, "Names
      # and normalization"): letters, digits, ".", "-", and "_", with a
      # letter or digit first and last.
      PYPI_NAME = /\A[A-Za-z0-9](?:[A-Za-z0-9._-]*[A-Za-z0-9])?\z/

      # What to write, in a message about the node.
      EXAMPLE = 'packages { rubygems "alibi" }'

      # The words that the command of an app of one program with no name of
      # its own takes in these packages: each package's name, npm's less
      # its scope, once each.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::Config::Packages.new(rubygems: "alibi", npm: nil, pypi: "alibi").command_names # => ["alibi"]
      #--
      # SPDX-SnippetEnd
      #++
      def command_names
        [rubygems, npm&.unscoped_name, pypi].compact.uniq
      end

      # The Packages that the +packages+ +node+ says, or +nil+ with no node.
      def self.from(node)
        return nil if node.nil?

        nodes = node.only(children: NODES).block(EXAMPLE)
        new(rubygems: gem_name(nodes.one("rubygems")), npm: NpmPackage.from(nodes.one("npm")), pypi: pypi_name(nodes.one("pypi")))
      end

      private_class_method def self.gem_name(node) # :nodoc:
        return nil if node.nil?

        name = node.text('rubygems "alibi"')
        return name if name.match?(GEM_NAME)

        node.refuse("is a gem's name, such as rubygems \"alibi\": letters, digits, periods, hyphens, and underscores, " \
          "with at least one letter and no punctuation first, not #{name.inspect}")
      end

      private_class_method def self.pypi_name(node) # :nodoc:
        return nil if node.nil?

        name = node.text('pypi "alibi"')
        return name if name.match?(PYPI_NAME)

        node.refuse("is a name on PyPI, such as pypi \"alibi\": letters, digits, periods, hyphens, and underscores, " \
          "with a letter or digit first and last, not #{name.inspect}")
      end
    end
  end
end
