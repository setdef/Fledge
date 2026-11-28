# frozen_string_literal: true

# A suite that passes, and warns on standard error, which fledge ios run and fledge android run
# prints to its own.
require "minitest/autorun"

class PassesTest < Minitest::Test
  def test_passes
    warn "PhoneTests warns on standard error"
    assert_equal 2, 1 + 1
  end
end
