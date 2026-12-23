# frozen_string_literal: true

require_relative "test_helper"

class LicensePolicyTest < Minitest::Test
  def test_rules_each_license_as_outfit_does
    expected = {
      "MIT" => :both,
      "Apache-2.0" => :both,
      "bzip2-1.0.6" => :both,
      "CDLA-Permissive-2.0" => :both,
      "OFL-1.1" => :both,
      "BSDL" => :both,
      "LicenseRef-MinGW-w64-runtime" => :both,
      "LicenseRef-public-domain" => :both,
      "LicenseRef-Unicode-mapping-files" => :both,
      "LicenseRef-X0213-tables" => :both,
      "HPND-Markus-Kuhn" => :both,
      "Ruby-pty" => :both,
      "MPL-2.0" => :opt_in_only,
      "CPL-1.0" => :opt_in_only,
      "CC-BY-2.5" => :opt_in_only,
      "LGPL-2.1-only" => :opt_in_only,
      "LGPL-3.0-or-later" => :opt_in_only,
      "GPL-2.0-or-later" => :opt_in_only,
    }

    expected.each { |expression, ruling| assert_ruling ruling, expression }
  end

  def test_has_no_ruling_where_outfit_has_none
    [
      "GPL-2.0-only",
      "GPL-3.0-or-later",
      "AGPL-3.0-or-later",
      "EPL-2.0",
      "Unicode-DFS-2016",
      "WTFPL",
      "Unlicense",
      "blessing",
      "NOASSERTION",
      "LicenseRef-unknown",
      "",
      "(MIT",
      "MIT)",
      "MIT OR",
      "MIT AND",
].each do |expression|
      assert_nil Fledge::LicensePolicy.ruling(expression), expression
    end
  end

  def test_takes_the_most_permissive_alternative_and_the_strictest_part
    expected = {
      "Ruby OR BSD-2-Clause" => :both,
      "GPL-1.0-or-later OR Artistic-1.0-Perl" => :both,
      "BSD-3-Clause OR GPL-2.0-only" => :both,
      "MIT AND MPL-2.0" => :opt_in_only,
      "LGPL-3.0-or-later OR GPL-2.0-or-later" => :opt_in_only,
      "Zlib AND bzip2-1.0.6 AND CPL-1.0" => :opt_in_only,
      "(MIT OR LGPL-2.1-or-later) AND Apache-2.0" => :both,
      "MIT OR GPL-2.0-only" => :both,
      "LGPL-2.1-only OR GPL-2.0-only" => :opt_in_only,
      "MIT AND GPL-2.0-only" => nil,
      "CPL-1.0 AND WTFPL" => nil,
      "GPL-2.0-only OR WTFPL" => nil,
    }

    expected.each { |expression, ruling| assert_ruling ruling, expression }
  end

  def test_counts_an_exception_only_where_outfit_rules_on_it
    expected = {
      "GPL-3.0-or-later WITH GCC-exception-3.1" => :both,
      "GPL-2.0-only WITH GCC-exception-2.0" => :both,
      "Apache-2.0 WITH LLVM-exception" => :both,
      "GPL-3.0-or-later WITH Bison-exception-2.2" => :both,
      "GPL-2.0-only WITH Bison-exception-2.2" => nil,
      "MPL-2.0 WITH LLVM-exception" => :opt_in_only,
      "GPL-2.0-only WITH Classpath-exception-2.0" => nil,
      "LGPL-2.1-only WITH Classpath-exception-2.0" => :opt_in_only,
      "MIT WITH Classpath-exception-2.0" => :both,
      "(Apache-2.0) WITH LLVM-exception" => :both,
    }

    expected.each { |expression, ruling| assert_ruling ruling, expression }
  end

  def test_a_gems_declared_licenses_are_alternatives
    assert_equal "Ruby OR BSD-2-Clause", Fledge::LicensePolicy.gem_license(%w[Ruby BSDL])
    assert_equal "MIT", Fledge::LicensePolicy.gem_license(%w[MIT MIT])
    assert_equal "NOASSERTION", Fledge::LicensePolicy.gem_license([])
  end

  private def assert_ruling(ruling, expression)
    actual = Fledge::LicensePolicy.ruling(expression)
    ruling.nil? ? assert_nil(actual, expression) : assert_equal(ruling, actual, expression)
  end
end
