# frozen_string_literal: true

require_relative "../error"

module Fledge
  class Config
    # What a project's <tt>fledge.kdl</tt> says in its +macos+ node: the
    # build number of its macOS app.
    #
    # A macOS app has two versions in its <tt>Info.plist</tt>:
    # +CFBundleShortVersionString+, the one people see, and
    # +CFBundleVersion+, the build, which the App Store and an updater
    # such as Sparkle compare to tell one upload or download from the
    # next. Fledge derives both from the app's +version+ (Fledge::MacBundle),
    # so two builds of one version cannot differ; +build+ sets the second,
    # as Tauri's <tt>bundleVersion</tt> and Briefcase's +build+ do.
    #
    # This class reads the node's braces: its +build+, one to three whole
    # numbers between periods, Apple's rule for +CFBundleVersion+. The
    # libraries a Mac app ships from the developer's computer are written
    # in <tt>accept-additional-license-obligations</tt> (Config::Libraries).
    #
    # Use it through Fledge::Config#macos.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   # fledge.kdl:
    #   #   macos {
    #   #       build "1.2.3"
    #   #   }
    #   Fledge::Config.load("path/to/project").macos.build             # => "1.2.3"
    #--
    # SPDX-SnippetEnd
    #++
    class Macos < Data.define(:build)
      ##
      # :attr_reader: build
      # The app's +CFBundleVersion+, or +nil+ for the one Fledge derives
      # from its version.

      # The nodes the node's braces may hold.
      NODES = %w[build].freeze

      # A +CFBundleVersion+: one to three whole numbers between periods,
      # as Apple's Information Property List reference requires.
      BUILD = /\A[0-9]+(?:\.[0-9]+){0,2}\z/

      # What the +macos+ +node+ says, or +nil+ when there is no such node.
      # Raises Fledge::Error, naming the file and the node, when its
      # braces hold a node Fledge does not know or a value it cannot take.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   # fledge.kdl:
      #   #   macos {
      #   #       build "42"
      #   #   }
      #   node = Fledge::Config::Document.read("path/to/project/fledge.kdl").one("macos")
      #   Fledge::Config::Macos.from(node).build             # => "42"
      #--
      # SPDX-SnippetEnd
      #++
      def self.from(node)
        return nil if node.nil?

        nodes = node.only(children: NODES).block('macos { build "42" }')
        new(build: build(nodes.one("build")))
      end

      # The build at +node+: a string of BUILD's form, or +nil+ when there
      # is no such node.
      private_class_method def self.build(node) # :nodoc:
        return nil if node.nil?

        value = node.only.one('build "42"')
        node.refuse("takes a string; quote it, as in build \"#{value}\"") if value.is_a?(Numeric)
        value = node.text('build "42"')
        return value if value.match?(BUILD)

        node.refuse("must be one to three whole numbers between periods, as Apple's CFBundleVersion is, " \
          "such as \"42\" or \"1.2.3\", not #{value.inspect}")
      end
    end
  end
end
