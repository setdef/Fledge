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
].each do |expression|
      assert Fledge::LicenseExpression.valid?(expression), expression
    end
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
