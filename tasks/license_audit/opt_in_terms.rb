# frozen_string_literal: true

class LicenseAudit
  # What a license that Outfit rules "opt-in only" asks, as far as Fledge
  # answers for it: which license of an expression docs/reference/licensing.md
  # tells a developer to take, and whether that one asks for source.
  module OptInTerms
    # The licenses the page has a text for, and the text of each.
    TEXTS = {
      "LGPL-2.1-only" => :lgpl_2_1,
      "LGPL-2.1-or-later" => :lgpl_2_1,
      "LGPL-3.0-only" => :lgpl_3_0,
      "LGPL-3.0-or-later" => :lgpl_3_0,
    }.freeze

    # The license of +expression+ that the page tells a developer to take:
    # the first of its alternatives that the page has a text for, or nil.
    def self.chosen(expression)
      expression.split(" OR ").find { |license| TEXTS.key?(license) }
    end

    # Whether whoever gives +expression+'s code to others owes them its
    # source, as under the LGPL and the GPL: judged by the license the page
    # tells a developer to take, or else by every alternative.
    def self.asks_source?(expression)
      taken = chosen(expression)
      (taken ? [taken] : expression.split(" OR ")).all? { |license| license.match?(/\b[AL]?GPL-/) }
    end
  end
end
