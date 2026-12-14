# frozen_string_literal: true

require_relative "../error"

module Fledge
  class Config
    # A project's opt-in to the licenses of its platforms' opt-in runtimes
    # (ADR 111), in its <tt>fledge.kdl</tt>: the top-level
    # +accept-additional-license-obligations+ node, <tt>#true</tt>.
    #
    # Opting in is the developer's alone, since only the developer knows
    # what an app shows its users and what its terms allow, so the node
    # takes only <tt>#true</tt>: a project that hasn't opted in writes
    # nothing. It covers every platform of the project, so a project is on
    # the opt-in runtime of each platform that has one and on the default
    # runtime of each that doesn't (Fledge::Platform#opt_in_runtime?).
    #
    # The +copyleft-runtime+ node, which chose one system's runtime from
    # that system's braces, is refused wherever it is written, with the
    # line to write instead.
    #
    # Use it through Fledge::Config#accept_additional_license_obligations.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl:
    #   #   accept-additional-license-obligations #true
    #   Fledge::Config.load("path/to/project").accept_additional_license_obligations # => true
    #--
    # SPDX-SnippetEnd
    #++
    module AdditionalLicenseObligations
      # The node's name.
      NODE = "accept-additional-license-obligations"

      # How the node is written.
      EXAMPLE = "#{NODE} #true"

      # The node that chose one system's opt-in runtime, which Fledge
      # refuses.
      REPLACED = "copyleft-runtime"

      # The nodes whose braces the replaced node was, or could be, written in.
      SYSTEMS = %w[linux windows macos ios android].freeze

      # +true+ when +nodes+, the file's own, opt in, or +nil+ when they
      # don't say. Raises Fledge::Error for any value but <tt>#true</tt>.
      def self.accepted(nodes) # :nodoc:
        node = nodes.one(NODE) or return nil
        return true if node.flag(EXAMPLE)

        node.refuse("takes only #true; a project that hasn't opted in leaves the node out")
      end

      # Refuses the replaced node, whatever its value, among the file's own
      # +nodes+ and in the braces of each system in SYSTEMS.
      def self.refuse_replaced(nodes) # :nodoc:
        replaced = nodes.every(REPLACED) + SYSTEMS.flat_map { |system| nodes.every(system).flat_map { |node| node.children.every(REPLACED) } }
        replaced.each do |node|
          node.refuse("was replaced by #{NODE}, which opts in every platform of the project. " \
            "To opt in, write #{EXAMPLE} at the top level of the file. Either way, delete this line")
        end
      end
    end
  end
end
