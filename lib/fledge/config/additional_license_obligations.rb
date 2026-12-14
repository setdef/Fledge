# frozen_string_literal: true

require_relative "../error"
require_relative "libraries"
require_relative "opt_in_components"
require_relative "visual_c_runtime"

module Fledge
  class Config
    # What a project accepts that adds to what its developer owes (ADR
    # 111), in its <tt>fledge.kdl</tt>: the top-level
    # +accept-additional-license-obligations+ node, which takes its
    # choices in braces. Whatever is in an app and asks more than keeping
    # a notice is there only because the project chose it here, and the
    # developer answers for it. No choice implies another, and a project
    # writes only the ones it accepts:
    #
    # * +opt-in-components+ (Config::OptInComponents)
    # * +libraries+ (Config::Libraries)
    # * +visual-c-runtime+ (Config::VisualCRuntime)
    #
    # A node with no choice is refused, and so is every older form of a
    # choice, with the lines to write instead.
    #
    # Use it through Fledge::Config.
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
    #   #       libraries "libSDL3.0.dylib"
    #   #   }
    #   config = Fledge::Config.load("path/to/project")
    #   config.opt_in_components?          # => true
    #   config.shipped_libraries("darwin") # => ["libSDL3.0.dylib"]
    #--
    # SPDX-SnippetEnd
    #++
    class AdditionalLicenseObligations < Data.define(:opt_in_components, :libraries, :visual_c_runtime)
      ##
      # :attr_reader: opt_in_components
      # +true+ when the project chose the opt-in runtimes, or +nil+.

      ##
      # :attr_reader: libraries
      # The file names of the libraries the project ships from this
      # computer, or +nil+.

      ##
      # :attr_reader: visual_c_runtime
      # +true+ when the project ships Microsoft's Visual C++ DLLs from
      # this computer, or +nil+.

      # The node's name.
      NODE = "accept-additional-license-obligations"

      # The choices the node takes, by name.
      CHOICES = [OptInComponents::NODE, Libraries::NODE, VisualCRuntime::NODE].freeze

      # The node, written to opt in.
      EXAMPLE = "#{NODE} { #{OptInComponents::EXAMPLE} }"

      # The node, written to copy Microsoft's DLLs.
      BLOCK_VISUAL_C = "#{NODE} { #{VisualCRuntime::EXAMPLE} }"

      # The node as a line to write that holds +choice+.
      def self.block(choice)
        "#{NODE} { #{choice} }"
      end

      # The node of +nodes+, the file's own, or +nil+ when the file has
      # none. Raises Fledge::Error for an older form of a choice, for a
      # node with no choice, and for a choice the node doesn't take.
      def self.from(nodes) # :nodoc:
        OptInComponents.refuse_replaced(nodes, NODE, EXAMPLE)
        Libraries.refuse_replaced(nodes)
        VisualCRuntime.refuse_replaced(nodes)
        node = nodes.one(NODE) or return nil
        children = node.only(children: CHOICES).block(EXAMPLE)
        node.refuse("takes at least one choice: #{Node.sentence(CHOICES)}; to opt in, write #{EXAMPLE}") if children.list.empty?
        new(opt_in_components: OptInComponents.from(children), libraries: Libraries.from(children), visual_c_runtime: VisualCRuntime.from(children, nodes))
      end
    end
  end
end
