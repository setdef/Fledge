# frozen_string_literal: true

require_relative "../error"

module Fledge
  class Config
    # The choice of a system's copyleft runtimes in a project's
    # <tt>fledge.kdl</tt> (ADR 108): the +copyleft-runtime+ node in the
    # +linux+ and +windows+ nodes' braces, <tt>#true</tt> or
    # <tt>#false</tt>.
    #
    # The choice is the project's, and it is made once for each system,
    # since the licenses a developer accepts for a Linux app say nothing of
    # a Windows one. A person may well write the node where no system can
    # take it: at the file's top level, or for a system that has no
    # copyleft runtime. Fledge would refuse it there as a node it doesn't
    # know, which reads as a misspelling, so this module refuses it first
    # and says why.
    #
    # Use it through Fledge::Config#copyleft_runtime?.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl:
    #   #   linux {
    #   #       copyleft-runtime #true
    #   #   }
    #   Fledge::Config.load("path/to/project").copyleft_runtime?("linux")   # => true
    #   Fledge::Config.load("path/to/project").copyleft_runtime?("windows") # => false
    #--
    # SPDX-SnippetEnd
    #++
    module CopyleftRuntime
      # The node's name.
      NODE = "copyleft-runtime"

      # How the node is written.
      EXAMPLE = "#{NODE} #true".freeze

      # The systems that have no copyleft runtime, by the node a project
      # describes each in.
      WITHOUT = { "macos" => "macOS", "ios" => "iOS", "android" => "Android" }.freeze

      # Whether +nodes+, those in a system's braces, choose its copyleft
      # runtimes: +false+ when they don't say.
      def self.chosen?(nodes) # :nodoc:
        nodes.flag(NODE, EXAMPLE) || false
      end

      # Refuses the node, whatever its value, among the file's own +nodes+
      # and in the braces of each system in WITHOUT.
      def self.refuse_misplaced(nodes) # :nodoc:
        nodes.every(NODE).each { |node| node.refuse("is chosen for each system; write it in that system's braces, such as linux { #{EXAMPLE} }") }
        WITHOUT.each do |name, system|
          nodes.every(name).flat_map { |node| node.children.every(NODE) }.each do |node|
            node.refuse("has no place here, since #{system} has no copyleft runtime; leave it out")
          end
        end
      end
    end
  end
end
