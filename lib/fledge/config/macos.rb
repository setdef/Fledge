# frozen_string_literal: true

require_relative "../error"
require_relative "../platform"

module Fledge
  class Config
    # The project's <tt>macos</tt> node: what a Mac app needs that only a
    # Mac would read.
    #
    # [minimum_version] The oldest macOS the app runs on, or +nil+ for the
    #                   one Fledge's runtime runs on (Platform::MACOS_MINIMUM).
    # [entitlements] The path in the project of the property list of what the
    #                app asks macOS to allow it, or +nil+.
    # [info_plist] The path in the project of the property list of the keys a
    #              windowed app's Info.plist has beside Fledge's, or +nil+.
    class Macos < Data.define(:minimum_version, :entitlements, :info_plist)
      # The nodes it takes.
      NODES = %w[minimum-version entitlements info-plist].freeze

      # A macOS's version as Apple writes one, such as 27.0 or 27.0.1: two
      # or three numbers between periods, each with no leading zero.
      VERSION = /\A[1-9]\d?(?:\.(?:0|[1-9]\d?)){1,2}\z/

      # The node in an example.
      EXAMPLE = 'minimum-version "27.0"'

      # The values of the <tt>macos</tt> +node+, or +nil+ without one.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::Config::Macos.from(nil) # => nil
      #--
      # SPDX-SnippetEnd
      #++
      def self.from(node)
        return nil if node.nil?

        nodes = node.only(children: NODES).block("macos { #{EXAMPLE} }")
        new(minimum_version: version(nodes.one("minimum-version")), entitlements: list(nodes.one("entitlements"), 'entitlements "app.entitlements"'),
          info_plist: list(nodes.one("info-plist"), 'info-plist "Info.plist"'))
      end

      # The line that has a project's app need macOS +version+.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::Config::Macos.line("27.0") # => "macos { minimum-version \"27.0\" }"
      #--
      # SPDX-SnippetEnd
      #++
      def self.line(version)
        "macos { minimum-version \"#{version}\" }"
      end

      private_class_method def self.list(node, example) # :nodoc:
        Config.file(node.text(example), node, example) if node
      end

      private_class_method def self.version(node) # :nodoc:
        value = node&.text(EXAMPLE)
        return value unless node && value

        node.refuse("must be a macOS version, such as \"27.0\", not #{value.inspect}") unless value.match?(VERSION)
        return value if Gem::Version.new(value) >= Gem::Version.new(Platform::MACOS_MINIMUM)

        node.refuse("must be #{Platform::MACOS_MINIMUM}, the oldest macOS Fledge's runtime runs on, or newer, not #{value.inspect}")
      end
    end
  end
end
