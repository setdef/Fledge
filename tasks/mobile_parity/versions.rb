# frozen_string_literal: true

class MobileParity
  # The version and the build number that an app's fledge.kdl gives, as
  # each phone's tools must show them in what they built: iOS's
  # CFBundleShortVersionString and CFBundleVersion in the app's
  # Info.plist, which Xcode writes, and Android's versionName and
  # versionCode in the APK's manifest, which the SDK's aapt2 reads, and
  # in the release bundle's, which bundletool reads. What a check expects
  # comes from fledge.kdl, and what it compares with comes from the built
  # result, never from the project Fledge wrote, so a number lost on the
  # way from one to the other fails the check.
  class Versions < Data.define(:ios_version, :ios_build, :android_name, :android_code)
    # The versions +app+'s fledge.kdl gives, or its gemspec's, numbered
    # as each phone's project numbers them.
    def self.of(app)
      identity = Fledge::App.at(File.expand_path(app.path, ROOT)).identity
      version = Fledge::MacBundle.bundle_version(identity.version)
      new(ios_version: version, ios_build: identity.build || version, android_name: identity.version,
        android_code: Fledge::MobileProject::Android.version_code(identity.version, build: identity.build))
    end

    # The versionCode and versionName that aapt2 dump badging prints in
    # its package line, +badging+, each nil when the line has none.
    def self.badged(badging)
      badging.match(/^package: .*? versionCode='(\d+)' versionName='([^']*)'/)&.captures || [nil, nil]
    end

    # What is wrong with the Info.plist +info+ (a Hash) of an app that
    # Xcode built, one message for each number that is not the one
    # fledge.kdl gives.
    def ios_problems(info)
      {
        "CFBundleShortVersionString" => ios_version,
        "CFBundleVersion" => ios_build,
      }.filter_map { |key, expected| mismatch("Info.plist's #{key}", info[key], expected) }
    end

    # What is wrong with the versionCode and versionName that Android's
    # tools read, +code+ and +name+ (each a String, or nil when a tool
    # found none).
    def android_problems(code, name)
      [mismatch("versionCode", code, android_code.to_s), mismatch("versionName", name, android_name)].compact
    end

    private def mismatch(what, found, expected)
      "#{what} is #{found.inspect}, not #{expected.inspect}" unless found == expected
    end
  end
end
