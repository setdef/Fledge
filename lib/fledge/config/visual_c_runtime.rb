# frozen_string_literal: true

require_relative "../error"

module Fledge
  class Config
    # The choice to copy Microsoft's Visual C++ DLLs from the developer's
    # computer into a Windows app: the +visual-c-runtime+ node in braces of
    # <tt>accept-additional-license-obligations</tt>
    # (Config::AdditionalLicenseObligations). Microsoft allows the copy
    # only to licensed Visual Studio users, who answer for it.
    #
    # Having the setup program download the DLLs from Microsoft ships
    # none, so it stays in the +windows+ node as
    # <tt>visual-c-runtime central</tt> (Config::Windows). A project that
    # writes both is refused, as is the older <tt>visual-c-runtime
    # "local"</tt> of +windows+, with the line to write instead.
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
    #   #       visual-c-runtime
    #   #   }
    #   Fledge::Config.load("path/to/project").visual_c_runtime # => "local"
    #--
    # SPDX-SnippetEnd
    #++
    module VisualCRuntime
      # The choice's node name.
      NODE = "visual-c-runtime"

      # How the choice is written.
      EXAMPLE = NODE

      # +true+ when +children+, the braces of the obligations node, choose
      # it, or +nil+. Raises Fledge::Error, naming the node, when the
      # file's +windows+ node (+nodes+) also chooses +central+.
      def self.from(children, nodes) # :nodoc:
        chosen = children.bare(NODE, EXAMPLE) or return nil
        central = nodes.one("windows")&.children&.one(NODE)
        central&.refuse("is written beside #{NODE} in #{AdditionalLicenseObligations::NODE}, which ships Microsoft's DLLs from this computer, " \
          "and central ships none. Write only one of them")
        chosen
      end

      # Refuses <tt>windows { visual-c-runtime "local" }</tt> with the line
      # to write instead.
      def self.refuse_replaced(nodes) # :nodoc:
        nodes.every("windows").each do |windows|
          windows.children.every(NODE).each do |node|
            next unless node.values == ["local"]

            node.refuse("local was replaced by #{AdditionalLicenseObligations::NODE}, which holds every choice that adds to what you owe. " \
              "To copy Microsoft's DLLs from this computer, write #{AdditionalLicenseObligations::BLOCK_VISUAL_C} at the top level of the file, and delete this line")
          end
        end
      end
    end
  end
end
