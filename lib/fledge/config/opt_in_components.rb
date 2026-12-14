# frozen_string_literal: true

require_relative "../error"

module Fledge
  class Config
    # The choice of the opt-in runtime on every platform that has one, and
    # of whatever Fledge adds only with it, such as AppImages (ADR 111):
    # the +opt-in-components+ node in braces of
    # <tt>accept-additional-license-obligations</tt>
    # (Config::AdditionalLicenseObligations).
    #
    # The two older ways to opt in are refused with the lines to write
    # instead: the node's own value, <tt>#true</tt>, and
    # +copyleft-runtime+, which chose one system's runtime, wherever it is
    # written.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl:
    #   #   accept-additional-license-obligations {
    #   #       opt-in-components
    #   #   }
    #   Fledge::Config.load("path/to/project").opt_in_components? # => true
    #--
    # SPDX-SnippetEnd
    #++
    module OptInComponents
      # The choice's node name.
      NODE = "opt-in-components"

      # How the choice is written.
      EXAMPLE = NODE

      # The node that chose one system's opt-in runtime, which Fledge
      # refuses.
      REPLACED = "copyleft-runtime"

      # The nodes whose braces the replaced node was, or could be, written in.
      SYSTEMS = %w[linux windows macos ios android].freeze

      # +true+ when +children+, the braces of the obligations node, choose
      # it, or +nil+.
      def self.from(children) # :nodoc:
        children.bare(NODE, EXAMPLE)
      end

      # Refuses, among the file's own +nodes+ and in the braces of each
      # system in SYSTEMS, the replaced node whatever its value, and the
      # obligations node (+name+) given a value, with the line to write
      # instead.
      def self.refuse_replaced(nodes, name, block) # :nodoc:
        replaced = nodes.every(REPLACED) + SYSTEMS.flat_map { |system| nodes.every(system).flat_map { |node| node.children.every(REPLACED) } }
        replaced.each do |node|
          node.refuse("was replaced by #{name}, which opts in every platform of the project. " \
            "To opt in, write #{block} at the top level of the file. Either way, delete this line")
        end
        nodes.every(name).each do |node|
          next if node.values.empty?

          node.refuse("takes its choices in braces and not a value; to opt in, write #{block}")
        end
      end
    end
  end
end
