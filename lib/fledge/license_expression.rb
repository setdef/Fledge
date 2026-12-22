# frozen_string_literal: true

require "rubygems"
require "rubygems/util/licenses"

module Fledge
  # Whether a text is an SPDX license expression, which is what
  # <tt>fledge.kdl</tt>'s +license+ takes and what a package's registry
  # reads (Annex D of the SPDX specification): license identifiers, with
  # <tt>+</tt> and +WITH+ an exception, joined by +AND+ and +OR+, with
  # parentheses. It doesn't say whether an identifier is on SPDX's list,
  # which Fledge doesn't carry; a registry that checks the list does.
  #
  # === Example
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   Fledge::LicenseExpression.valid?("MIT OR Apache-2.0") # => true
  #   Fledge::LicenseExpression.valid?("Apache 2.0")        # => false
  #--
  # SPDX-SnippetEnd
  #++
  module LicenseExpression
    # One license or exception identifier.
    ID = /(?!(?:AND|OR|WITH)(?![A-Za-z0-9.-]))(?:DocumentRef-[A-Za-z0-9.-]+:)?[A-Za-z0-9][A-Za-z0-9.-]*\+?/

    # A whole expression.
    EXPRESSION = /\A(?<expression>(?<term>\( *\g<expression> *\)|#{ID}(?: WITH #{ID})?)(?: (?:AND|OR) \g<term>)*)\z/

    # Whether +text+ is an SPDX license expression.
    def self.valid?(text)
      EXPRESSION.match?(text)
    end

    # What to warn of each license in the expression +text+ that RubyGems'
    # copy of SPDX's list doesn't have, with the identifier RubyGems
    # suggests where it has one to suggest. A warning and no refusal, since
    # an identifier can be newer than the RubyGems that runs the build.
    def self.warnings(text)
      text.split(/[()]| (?:AND|OR) /).map(&:strip).reject(&:empty?).reject { |license| Gem::Licenses.match?(license) }.uniq.map do |license|
        suggestion = Gem::Licenses.suggestions(license)&.first
        "#{license}, which isn't on RubyGems' list of SPDX identifiers#{". Did you mean #{suggestion}?" if suggestion}"
      end
    end
  end
end
