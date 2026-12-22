# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/license_audit"

# Where an app for a phone holds the files of the runtime's ruby
# (LicenseAudit::PhoneApp).
class LicenseAuditPhoneAppTest < Minitest::Test
  SLICES = %w[ios-arm64 ios-arm64-simulator].map { |slice| "OutfittedRuby.xcframework/#{slice}" }.freeze

  def setup
    @tree = Dir.mktmpdir("license-audit-phone-app")
  end

  def teardown
    FileUtils.rm_rf(@tree)
  end

  # fledge ios project makes a framework of each library outfit.links lists,
  # and the app holds the one of the slice it is built for.
  def test_an_ios_app_holds_a_listed_library_once_as_its_framework
    SLICES.each do |slice|
      FileUtils.mkdir_p(File.join(@tree, slice))
      File.write(File.join(@tree, slice, "outfit.links"), "OutfittedRuby\tlib/libruby.dylib\nOutfittedRubyGMP\tlib/libgmp.dylib\n")
    end

    assert_equal ["Frameworks/OutfittedRubyGMP.framework/OutfittedRubyGMP"], app.paths(SLICES.map { |slice| "#{slice}/lib/libgmp.dylib" })
    assert_equal ["libexec/words.txt"], app.paths(SLICES.map { |slice| "#{slice}/libexec/words.txt" })
  end

  def test_an_apk_holds_a_native_library_of_outfits_aar_in_the_folder_of_its_abi
    assert_equal %w[lib/arm64-v8a/libgmp.so lib/x86_64/libgmp.so], app.paths(%w[OutfittedRuby.aar!jni/arm64-v8a/libgmp.so OutfittedRuby.aar!jni/x86_64/libgmp.so])
  end

  def test_a_desktops_app_holds_a_file_where_its_runtime_does
    assert_equal %w[lib/libgmp.so.10 ruby/bin/libgmp-10.dll], app.paths(%w[lib/libgmp.so.10 ruby/bin/libgmp-10.dll])
  end

  private def app = LicenseAudit::PhoneApp.new(@tree)
end
