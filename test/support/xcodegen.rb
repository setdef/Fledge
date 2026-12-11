# frozen_string_literal: true

# What a test that writes an iOS project shares
# (test/mobile_build_test.rb and test/mobile_gem_host_test.rb): fledge ios
# project has XcodeGen write the Xcode project, so on a computer without
# it the test skips, unless FLEDGE_REQUIRE_XCODEGEN is set, as CI's macOS
# leg sets it once it has installed XcodeGen, where a skip would pass a
# leg that ran none of them.
module XcodeGenRequired
  # Whether an executable named xcodegen is in one of the PATH's folders.
  def xcodegen?
    ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? { |folder| File.executable?(File.join(folder, "xcodegen")) }
  end

  # Skips the test, or fails it when FLEDGE_REQUIRE_XCODEGEN is set,
  # unless XcodeGen is there.
  def needs_xcodegen
    return if xcodegen?

    message = "this computer has no XcodeGen"
    ENV["FLEDGE_REQUIRE_XCODEGEN"] ? flunk(message) : skip(message)
  end
end
