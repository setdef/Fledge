# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/stand_in_android"

# The Android targets of a build (Fledge::MobileExtensions::Targets):
# what each takes from the runtime and the NDK, both stand-ins here.
# test/integration/mobile_extensions_build_test.rb compiles with real ones.
class MobileAndroidTargetsTest < Minitest::Test
  include StandInAndroid

  def test_the_aars_libraries_are_unpacked_with_no_program_of_the_computers
    ndk = stand_in_ndk("x86_64-linux")

    targets = without_path { Fledge::MobileExtensions::Targets.new(work: @work).call(stand_in_android_runtime, ndk) }

    assert_equal %w[arm64-v8a x86_64], targets.map(&:abi)
    targets.each { |target| assert_equal "libruby of #{target.abi}", File.binread(File.join(target.libdir, "libruby.so")) }
  end

  # Windows renames no file that is open, and a project's runtime, the AAR
  # in it, is renamed into place.
  def test_the_aar_is_closed_once_unpacked
    ndk = stand_in_ndk("x86_64-linux")
    GC.disable
    Fledge::MobileExtensions::Targets.new(work: @work).call(stand_in_android_runtime, ndk)

    open = ObjectSpace.each_object(File).reject(&:closed?).map(&:path)

    assert_empty open.grep(/\.aar\z/)
  ensure
    GC.enable
  end

  def test_an_aar_that_reaches_outside_its_folder_is_refused
    tree = stand_in_android_runtime(members: { "jni/../../escaped" => "no" })

    assert_raises(Fledge::Error) { Fledge::MobileExtensions::Targets.new(work: @work).call(tree, stand_in_ndk("x86_64-linux")) }

    refute_path_exists File.join(@dir, "escaped")
  end
end
