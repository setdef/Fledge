# frozen_string_literal: true

require_relative "../error"
require_relative "../platform"

module Fledge
  class Config
    # The +npm+ node of +packages+: the name of the app's package on npm,
    # and every platform the developer publishes it for, which its main
    # package lists. Use it through Fledge::Config::Packages#npm.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl: packages { npm "alibi" { platforms x86_64-linux } }
    #   Fledge::Config.load("path/to/project").packages.npm.platforms # => ["x86_64-linux"]
    #--
    # SPDX-SnippetEnd
    #++
    class NpmPackage < Data.define(:name, :platforms)
      ##
      # :attr_reader: name
      # The main package's name, such as <tt>alibi</tt> or
      # <tt>@example/alibi</tt>.

      ##
      # :attr_reader: platforms
      # The platforms' names, each once, as Fledge::Platform names them.

      # npm's rule for the name of a new package (validate-npm-package-name):
      # lower-case letters, digits, ".", "-", and "_", with a letter or
      # digit first, and a scope before it or not.
      NAME = %r{\A(?!(?:node_modules|favicon\.ico)\z)(?:@[a-z0-9-][a-z0-9._-]*/)?[a-z0-9][a-z0-9._-]*\z}

      # A platform Fledge has runtimes for.
      PLATFORM = /\A(?:#{Fledge::Platform::NAMES.join('|')})\z/

      # What to write, in a message about the node.
      EXAMPLE = "npm \"alibi\" {\n    platforms arm64-darwin x86_64-linux\n}"

      # The name less its scope, which the command of an app with no name
      # of its own takes.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::Config::NpmPackage.new(name: "@example/alibi", platforms: []).unscoped_name # => "alibi"
      #--
      # SPDX-SnippetEnd
      #++
      def unscoped_name
        name.split("/").last.to_s
      end

      # The NpmPackage that the +npm+ +node+ says, or +nil+ with no node.
      def self.from(node)
        return nil if node.nil?

        name = name_of(node)
        platforms = node.children.matching("platforms", PLATFORM, "platforms arm64-darwin x86_64-linux", "a platform: #{Fledge::Platform::NAMES.join(', ')}")
        node.refuse("lists no platforms; list every platform you publish, such as #{EXAMPLE}") if platforms.nil? || platforms.empty?

        new(name:, platforms:)
      end

      private_class_method def self.name_of(node) # :nodoc:
        name = node.only(children: %w[platforms]).one(EXAMPLE)
        return name if name.is_a?(String) && name.match?(NAME)

        node.refuse("is a package's name on npm, such as npm \"alibi\": lower-case letters, digits, periods, hyphens, and underscores, " \
          "with a letter or digit first, and a scope such as @example/ before it or not, not #{name.inspect}")
      end
    end
  end
end
