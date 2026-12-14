# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/mobile_parity"

# What the phone checks read back from the apps their tools built, the
# version and the build number, and what fledge.kdl says they must be.
# CI's macOS leg reads them from the Info.plist of the app Xcode built
# and of its archive, and its Linux leg from the APK with the SDK's aapt2
# and from the release bundle with bundletool.
class MobileVersionsTest < Minitest::Test
  def app(path) = MobileParity::APPS.find { |candidate| candidate.path == path }

  def mobile_app = MobileParity::Versions.of(app("test/fixtures/mobile_app"))

  # test/fixtures/mobile_app gives its version and a build that differs
  # from it, so that a phone's tools reading one for the other is seen.
  def test_the_fixture_names_a_version_and_a_build_that_differ
    versions = mobile_app

    assert_equal "1.2.3", versions.ios_version
    assert_equal "417", versions.ios_build
    assert_equal "1.2.3", versions.android_name
    assert_equal 417, versions.android_code
  end

  # An app that gives no build is numbered from its version, on each
  # phone as its own project makes it.
  def test_an_app_with_no_build_is_numbered_from_its_version
    versions = MobileParity::Versions.of(app("examples/hello"))

    assert_equal "0.0.0", versions.ios_version
    assert_equal "0.0.0", versions.ios_build
    assert_equal 1, versions.android_code
  end

  def test_an_info_plist_with_the_numbers_has_no_problem
    assert_empty mobile_app.ios_problems("CFBundleShortVersionString" => "1.2.3", "CFBundleVersion" => "417")
  end

  def test_an_info_plist_with_the_versions_swapped_names_each_key
    problems = mobile_app.ios_problems("CFBundleShortVersionString" => "417", "CFBundleVersion" => "1.2.3")

    assert_equal 2, problems.size
    assert_includes problems.first, "CFBundleShortVersionString is \"417\", not \"1.2.3\""
    assert_includes problems.last, "CFBundleVersion is \"1.2.3\", not \"417\""
  end

  def test_an_info_plist_without_the_keys_has_problems_too
    assert_equal 2, mobile_app.ios_problems({}).size
  end

  def aapt2_badging
    <<~BADGING
      package: name='com.setdef.fledge.MobileApp' versionCode='417' versionName='1.2.3' platformBuildVersionName='16' platformBuildVersionCode='36' compileSdkVersion='36'
      sdkVersion:'26'
      targetSdkVersion:'36'
    BADGING
  end

  def test_aapt2_badging_gives_the_version_code_and_name
    assert_equal ["417", "1.2.3"], MobileParity::Versions.badged(aapt2_badging)
    assert_equal [nil, nil], MobileParity::Versions.badged("sdkVersion:'26'\n")
  end

  def test_an_apk_with_the_numbers_has_no_problem
    assert_empty mobile_app.android_problems(*MobileParity::Versions.badged(aapt2_badging))
  end

  def test_an_apk_numbered_from_the_version_names_the_code
    code, name = MobileParity::Versions.badged(aapt2_badging.sub("versionCode='417'", "versionCode='1002003'"))

    assert_equal ["versionCode is \"1002003\", not \"417\""], mobile_app.android_problems(code, name)
  end

  def test_an_apk_with_the_wrong_name_names_it
    code, name = MobileParity::Versions.badged(aapt2_badging.sub("versionName='1.2.3'", "versionName='417'"))

    assert_equal ["versionName is \"417\", not \"1.2.3\""], mobile_app.android_problems(code, name)
  end

  def test_an_apk_without_the_numbers_has_problems
    assert_equal 2, mobile_app.android_problems(nil, nil).size
  end

  def test_an_app_is_found_by_its_path_and_a_path_that_is_none_is_refused
    assert_equal "Mobile App", MobileParity.app("test/fixtures/mobile_app").name
    assert_raises(RuntimeError) { MobileParity.app("test/fixtures/none") }
  end
end
