# frozen_string_literal: true

require_relative "published_platforms"

module Fledge
  class Config
    # The <tt>install-scripts</tt> node of <tt>fledge.kdl</tt>, which asks for
    # the scripts that install a console app from its releases
    # (Fledge::InstallScripts): every platform the developer publishes the app
    # for. Use it through Fledge::Config#install_scripts.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl: install-scripts { platforms x86_64-linux }
    #   Fledge::Config.load("path/to/project").install_scripts.platforms # => ["x86_64-linux"]
    #--
    # SPDX-SnippetEnd
    #++
    class InstallScripts < Data.define(:platforms)
      ##
      # :attr_reader: platforms
      # The platforms' names, each once, as Fledge::Platform names them.

      # What to write, in a message about the node.
      EXAMPLE = "install-scripts {\n    platforms arm64-darwin x86_64-linux\n}"

      # The InstallScripts that the +install-scripts+ +node+ says, or +nil+ with
      # no node.
      def self.from(node)
        return nil if node.nil?

        node.only(children: %w[platforms]).block(EXAMPLE)
        new(platforms: PublishedPlatforms.from(node, EXAMPLE))
      end
    end
  end
end
