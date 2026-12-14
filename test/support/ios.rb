# frozen_string_literal: true

# What the iOS integration tests share
# (test/integration/mobile_extensions_build_test.rb,
# test/integration/mobile_extensions_project_test.rb, and
# test/integration/mobile_default_gems_test.rb): on a computer that is
# not a Mac, or without the iOS runtime rake runtime[ios] writes, CMake,
# or Rust's iOS targets, the tests that need it skip, unless
# FLEDGE_REQUIRE_IOS is set, as CI's macOS leg sets it for its iOS
# integration tests step, where a skip would pass a step that ran none of them.
module IOSRequired
  def ios_missing(message)
    ENV["FLEDGE_REQUIRE_IOS"] ? flunk(message) : skip(message)
  end
end
