# frozen_string_literal: true

module Fledge
  # Xcode, whose tools compile every iOS slice of a gem's extensions and
  # finish every framework of an iOS app and of the iOS runtime.
  module Xcode
    # How to get Xcode, for the message when its tools are missing.
    INSTALL = "Install Xcode from the App Store or developer.apple.com, and run xcode-select --install."
  end
end
