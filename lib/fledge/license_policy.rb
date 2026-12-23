# frozen_string_literal: true

module Fledge
  # What Outfit rules of a license, which decides what Fledge may put in
  # an app (ADR 111).
  #
  # Outfit rules each license it has considered "both", which a default
  # ruby may contain, or "opt-in only", which only an opt-in ruby may
  # (https://github.com/outfit-rb/build-tools/blob/trunk/docs/contributors/licensing.md,
  # read at commit 41c47cbf49b6786614a40a9e991de54a1d4e2950). Fledge adds
  # nothing under a license that has no ruling there, since Fledge makes
  # no rulings of its own, so this module answers with Outfit's ruling on
  # an SPDX license expression, and with none for what Outfit hasn't ruled
  # on.
  #
  # An expression is read as SPDX 2.3, annex D, reads one: +OR+ takes the
  # most permissive alternative, +AND+ the strictest part, and
  # an exception counts only where Outfit rules on it.
  #
  # Use it to ask what Outfit rules of a license.
  #
  # === Examples
  #
  #--
  # SPDX-SnippetBegin
  # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
  # SPDX-License-Identifier: MIT-0
  #++
  #   Fledge::LicensePolicy.ruling("MIT")                         # => :both
  #   Fledge::LicensePolicy.ruling("Ruby OR BSD-2-Clause")        # => :both
  #   Fledge::LicensePolicy.ruling("LGPL-2.1-or-later")           # => :opt_in_only
  #   Fledge::LicensePolicy.ruling("GPL-3.0-only")                # => nil
  #   Fledge::LicensePolicy.gem_license(["MIT", "GPL-2.0-only"])  # => "MIT OR GPL-2.0-only"
  #--
  # SPDX-SnippetEnd
  #++
  module LicensePolicy
    # The licenses Outfit rules "both", by the SPDX identifier of each
    # license its rulings name. Outfit rules Ruby's license "both, as
    # BSD-2-Clause", and its MinGW-w64 runtime license by that name,
    # which runtime/licenses.yml writes LicenseRef-MinGW-w64-runtime. Its
    # rulings on statements that put code in the public domain, on
    # Unicode's mapping-file grant, on the grants without conditions of the
    # JIS X 0213 tables and of langinfo.c, and on pty.c's terms name no
    # identifier, so they are here by those Outfit's SBOMs give them:
    # LicenseRef-public-domain, LicenseRef-Unicode-mapping-files,
    # LicenseRef-X0213-tables, HPND-Markus-Kuhn, and Ruby-pty.
    BOTH = %w[
      Apache-2.0
      Artistic-1.0-Perl
      BSD-2-Clause
      BSD-3-Clause
      BSL-1.0
      bzip2-1.0.6
      CC0-1.0
      CDLA-Permissive-2.0
      HPND-Markus-Kuhn
      ICU
      ISC
      LicenseRef-MinGW-w64-runtime
      LicenseRef-Unicode-mapping-files
      LicenseRef-X0213-tables
      LicenseRef-public-domain
      MIT
      MIT-0
      OFL-1.1
      PSF-2.0
      Ruby
      Ruby-pty
      Unicode-3.0
      Zlib
      dtoa
    ].freeze

    # The licenses Outfit rules "opt-in only". Outfit rules LGPL-2.1 and
    # LGPL-3.0, and GPL-1.0-or-later and GPL-2.0-or-later, which SPDX
    # names -only and -or-later for the LGPL.
    OPT_IN_ONLY = %w[
      CC-BY-2.5
      CPL-1.0
      GPL-1.0-or-later
      GPL-2.0-or-later
      LGPL-2.1
      LGPL-2.1-only
      LGPL-2.1-or-later
      LGPL-3.0
      LGPL-3.0-only
      LGPL-3.0-or-later
      MPL-2.0
    ].freeze

    # The exceptions Outfit rules "both", each with the licenses it is
    # ruled for, or nil for any license: the GCC runtime library exception
    # and GCC-exception-2.0 stand alone, while LLVM's is ruled with
    # Apache-2.0 and Bison's with GPL-3.0-or-later. An exception not listed
    # counts for nothing, so what it follows is judged as if without it.
    EXCEPTIONS = {
      "GCC-exception-2.0" => nil,
      "GCC-exception-2.0-note" => nil,
      "GCC-exception-3.1" => nil,
      "LLVM-exception" => %w[Apache-2.0],
      "Bison-exception-2.2" => %w[GPL-3.0-or-later],
    }.freeze

    # The rulings, from the most permissive to the least: nil, for no
    # ruling, comes last.
    RULINGS = %i[both opt_in_only].freeze

    # Names gemspecs use that are not SPDX identifiers, and the SPDX
    # identifiers they mean.
    ALIASES = { "BSDL" => "BSD-2-Clause", "PSFL" => "PSF-2.0" }.freeze

    # The SPDX expression a gem's specification declares through its
    # +licenses+: each name mapped through ALIASES, alternatives joined by
    # +OR+, since RubyGems lists the licenses a gem may be taken under.
    # NOASSERTION when it declares none.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::LicensePolicy.gem_license(["Ruby", "BSDL"]) # => "Ruby OR BSD-2-Clause"
    #   Fledge::LicensePolicy.gem_license([])               # => "NOASSERTION"
    #--
    # SPDX-SnippetEnd
    #++
    def self.gem_license(licenses)
      return "NOASSERTION" if licenses.empty?

      licenses.map { |license| ALIASES.fetch(license, license) }.uniq.join(" OR ")
    end

    # Outfit's ruling on the SPDX expression +expression+: :both,
    # :opt_in_only, or nil when Outfit has no ruling on it, which an empty
    # or malformed expression, an unlisted license, and NOASSERTION all
    # are.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::LicensePolicy.ruling("GPL-3.0-or-later WITH GCC-exception-3.1") # => :both
    #   Fledge::LicensePolicy.ruling("MIT AND MPL-2.0")                         # => :opt_in_only
    #--
    # SPDX-SnippetEnd
    #++
    def self.ruling(expression)
      Expression.new(expression).ruling
    end

    # One SPDX license expression, parsed as it is judged.
    #
    # An expression is a small grammar (SPDX 2.3, annex D), and a ruling
    # needs all of it: a license chosen from alternatives, a license that
    # holds only with another, and an exception Outfit rules on.
    #
    # This class reads the expression's tokens once, by recursive descent,
    # and rules on each license as it reads it.
    #
    # Use it through LicensePolicy.ruling.
    #
    # === Example
    #
    #--
    # SPDX-SnippetBegin
    # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
    # SPDX-License-Identifier: MIT-0
    #++
    #   Fledge::LicensePolicy::Expression.new("(MIT OR LGPL-2.1-or-later) AND Apache-2.0").ruling
    #   # => :both
    #--
    # SPDX-SnippetEnd
    #++
    class Expression
      # Parses +text+.
      def initialize(text)
        @tokens = text.to_s.scan(/\(|\)|[A-Za-z0-9.+:-]+/)
        @malformed = false
      end

      # The ruling: one of LicensePolicy::RULINGS, or nil.
      #
      # === Example
      #
      #--
      # SPDX-SnippetBegin
      # SPDX-SnippetCopyrightText: 2026 setdef <kerrick@setdef.com>
      # SPDX-License-Identifier: MIT-0
      #++
      #   Fledge::LicensePolicy::Expression.new("(MIT").ruling # => nil
      #--
      # SPDX-SnippetEnd
      #++
      def ruling
        return nil if @tokens.empty?

        result = disjunction
        (@tokens.empty? && !@malformed) ? result : nil
      end

      # Licenses joined by OR: whoever ships may choose any, so the most
      # permissive ruling decides.
      private def disjunction
        operands("OR") { conjunction }.min_by { |ruling| rank(ruling) }
      end

      # Licenses joined by AND: each must hold, so the strictest ruling
      # decides.
      private def conjunction
        operands("AND") { exception }.max_by { |ruling| rank(ruling) }
      end

      # The ruling on each operand the block reads, for as long as
      # +operator+ joins another.
      private def operands(operator)
        rulings = [yield]
        rulings << yield while @tokens.first == operator && @tokens.shift
        rulings
      end

      # Where +ruling+ is in RULINGS, from most permissive to least.
      private def rank(ruling)
        RULINGS.index(ruling) || RULINGS.size
      end

      # A license followed by +WITH+ an exception: :both when Outfit rules
      # on the exception for that license, and else the license's own
      # ruling.
      private def exception
        base = @tokens.first
        ruling = atom
        return ruling unless @tokens.first == "WITH"

        @tokens.shift
        ruled_for = EXCEPTIONS.fetch(@tokens.shift.to_s, [])
        (ruled_for.nil? || ruled_for.include?(ALIASES.fetch(base.to_s, base.to_s))) ? :both : ruling
      end

      private def atom
        token = @tokens.shift
        @malformed = true if token.nil?
        return classify(token.to_s) unless token == "("

        inner = disjunction
        @malformed = true unless @tokens.shift == ")"
        inner
      end

      private def classify(id)
        id = ALIASES.fetch(id, id)
        return :both if BOTH.include?(id)

        :opt_in_only if OPT_IN_ONLY.include?(id)
      end
    end
  end
end
