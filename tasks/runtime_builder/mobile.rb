# frozen_string_literal: true

#--
# SPDX-FileCopyrightText: 2026 setdef <kerrick@setdef.com>
# SPDX-License-Identifier: MIT
#++

class RuntimeBuilder
  # What the phones' runtimes share: their platforms and targets, and where
  # the embedding API's C is. Each phone takes Outfit's ruby (ADR 110), and
  # its recipe (IOS, Android) adds Fledge's own library beside it.
  module Mobile
    # One slice of a mobile runtime: the target name Fledge gives it, what Ruby
    # calls its platform there, its
    # compiler's target triple, and for iOS the
    # SDK and XCFramework slice, or for Android the ABI.
    class Target < Data.define(:name, :ruby_platform, :triple, :sdk, :slice, :abi)
      def self.new(name:, ruby_platform:, triple:, sdk: nil, slice: nil, abi: nil)
        super
      end
    end

    # A mobile runtime: its name, which its release assets carry, the
    # platforms whose computers build it, and its targets.
    class Platform < Data.define(:name, :hosts, :targets)
      def windows?
        false
      end

      def opt_in_runtime?
        false
      end

      def to_s
        name
      end
    end

    # The oldest iOS a runtime runs on, which Outfit's iOS ruby declares.
    IOS_MINIMUM = "15.0"

    # The oldest Android: API 26, Android 8.0, the first whose C library
    # has nl_langinfo, which Ruby's localeinit.c calls.
    ANDROID_API = 26

    PLATFORMS = {
      "ios" => Platform.new(name: "ios", hosts: %w[arm64-darwin], targets: [
        Target.new(name: "arm64-ios", ruby_platform: "arm64-darwin", triple: "arm64-apple-ios#{IOS_MINIMUM}",
          sdk: "iphoneos", slice: "ios-arm64"),
        Target.new(name: "arm64-ios-simulator", ruby_platform: "arm64-darwin", triple: "arm64-apple-ios#{IOS_MINIMUM}-simulator",
          sdk: "iphonesimulator", slice: "ios-arm64-simulator"),
      ]),
      "android" => Platform.new(name: "android", hosts: %w[x86_64-linux arm64-darwin], targets: [
        Target.new(name: "aarch64-linux-android", ruby_platform: "aarch64-linux-android", triple: "aarch64-linux-android",
          abi: "arm64-v8a"),
        Target.new(name: "x86_64-linux-android", ruby_platform: "x86_64-linux-android", triple: "x86_64-linux-android",
          abi: "x86_64"),
      ]),
    }.freeze

    # Where the embedding API's C lives.
    MOBILE = File.join(ROOT, "runtime", "mobile")

    # The folder of Ruby's headers in the Ruby installed at +root+,
    # include/ruby-ABI, named as its library's folders are
    # (RuntimeBuilder.ruby_abi).
    def self.ruby_headers(root)
      File.join(root, "include", "ruby-#{RuntimeBuilder.ruby_abi(File.join(root, 'lib', 'ruby'))}")
    end
  end
end
