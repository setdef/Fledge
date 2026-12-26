# frozen_string_literal: true

require_relative "../error"

module Fledge
  class Config
    # The build number in a project's <tt>fledge.kdl</tt>: the top-level
    # +build+ node.
    #
    # An app has two numbers for a store and an updater to tell its
    # builds apart: the version a person sees, and a build number that
    # grows with each upload, such as macOS's and iOS's
    # +CFBundleVersion+ and Android's +versionCode+. A store refuses a
    # second upload of one number, so a developer who uploads the same
    # version again changes +build+, not +version+. Without it, each
    # system makes its number from the version.
    #
    # The value is one to three whole numbers between periods, quoted, as
    # Apple's Information Property List reference gives +CFBundleVersion+.
    # A +build+ node in the +macos+ node, which held it before, is refused,
    # with the line to write instead.
    #
    # Use it through Fledge::Config#build.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl:
    #   #   build "1.2.417"
    #   Fledge::Config.load("path/to/project").build # => "1.2.417"
    #--
    # SPDX-SnippetEnd
    #++
    module Build
      # The node's name.
      NODE = "build"

      # How the node is written.
      EXAMPLE = 'build "417"'

      # A build number: one to three whole numbers between periods.
      PATTERN = /\A[0-9]+(?:\.[0-9]+){0,2}\z/

      # The node that held the build number before.
      REPLACED = "macos"

      # The build number of +nodes+, the file's own, or +nil+ when it has
      # none. Raises Fledge::Error, naming the node, for a value that is
      # not a string of PATTERN's form.
      def self.from(nodes) # :nodoc:
        node = nodes.one(NODE) or return nil
        value = node.only.one(EXAMPLE)
        node.refuse("takes a string; quote it, as in build \"#{value}\"") if value.is_a?(Numeric)
        value = node.text(EXAMPLE)
        return value if value.match?(PATTERN)

        node.refuse("must be one to three whole numbers between periods, such as \"417\" or \"1.2.417\", not #{value.inspect}")
      end

      # Refuses a +macos+ node of +nodes+ that holds the build number, with
      # the line to write instead.
      def self.refuse_replaced(nodes) # :nodoc:
        nodes.every(REPLACED).each do |node|
          held = node.children.every(NODE)
          next if held.empty?

          kept = held.first&.values&.first
          line = kept.is_a?(String) ? "build #{kept.inspect}" : EXAMPLE
          node.refuse("was replaced by #{NODE}, a node at the top level of the file that every system with a build number reads. " \
            "Write #{line} at the top level of the file, and delete #{stale(node, held)}")
        end
      end

      # What of a +macos+ +node+ to delete: the whole node, when it holds
      # nothing but +held+, its build nodes.
      private_class_method def self.stale(node, held) # :nodoc:
        (node.children.list.size == held.size) ? "the #{REPLACED} node" : "#{NODE} from the #{REPLACED} node"
      end
    end
  end
end
