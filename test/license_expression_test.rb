# frozen_string_literal: true

require_relative "test_helper"

class LicenseExpressionTest < Minitest::Test
  def test_spdx_expressions_are_read
    [
      "MIT",
      "Apache-2.0",
      "MIT OR Apache-2.0",
      "GPL-2.0-or-later WITH Classpath-exception-2.0",
      "LGPL-2.1+",
      "(MIT OR Apache-2.0) AND Zlib",
      "LicenseRef-Proprietary",
      "DocumentRef-vendor:LicenseRef-1",
      "( MIT )",
      "((MIT))",
      "ANDROID-1.0",
].each do |expression|
      assert Fledge::LicenseExpression.valid?(expression), expression
    end
  end

  def test_an_identifier_rubygems_does_not_list_is_warned_of_with_what_it_suggests
    assert_empty Fledge::LicenseExpression.warnings("MIT OR (Apache-2.0 AND LicenseRef-Mine)")
    assert_empty Fledge::LicenseExpression.warnings("GPL-2.0-only WITH Classpath-exception-2.0")
    assert_equal ["Apache2, which isn't on RubyGems' list of SPDX identifiers. Did you mean Apache-2.0?"], Fledge::LicenseExpression.warnings("MIT OR Apache2 OR Apache2")
  end

  def test_an_identifier_rubygems_suggests_nothing_for_is_warned_of_alone
    assert_equal ["Q, which isn't on RubyGems' list of SPDX identifiers"], Fledge::LicenseExpression.warnings("Q")
  end

  def test_what_is_no_spdx_expression_is_refused
    [
      "",
      " ",
      "MIT License",
      "Apache 2.0",
      "MIT OR",
      "OR MIT",
      "MIT, Apache-2.0",
      "(MIT",
      "MIT)",
      "MIT and Zlib",
      "AND",
      "MIT WITH",
      "MIT\nOR Zlib",
      "()",
].each do |text|
      refute Fledge::LicenseExpression.valid?(text), text.inspect
    end
  end
end
