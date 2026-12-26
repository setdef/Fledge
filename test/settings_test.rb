# frozen_string_literal: true

require_relative "test_helper"
require "fledge/cli/settings"

# What the environment sets, as the config block of the usage spec that
# fledge packages describes it.
class SettingsTest < Minitest::Test
  def settings(env = {}) = Fledge::CLI::Settings.new(env)

  def test_the_first_variable_that_is_set_and_not_empty_gives_the_value
    both = settings({ "ANDROID_NDK_ROOT" => "/root", "ANDROID_NDK_HOME" => "/home" })
    empty = settings({ "ANDROID_NDK_ROOT" => "", "ANDROID_NDK_HOME" => "/home" })

    assert_equal ["/root", "ANDROID_NDK_ROOT"], [both["android.ndk"], both.variable("android.ndk")]
    assert_equal ["/home", "ANDROID_NDK_HOME"], [empty["android.ndk"], empty.variable("android.ndk")]
  end

  def test_a_setting_that_means_every_one_of_its_variables_gives_each
    assert_equal ["/a", "/b"], settings({ "ANDROID_SDK_ROOT" => "/b", "ANDROID_HOME" => "/a" }).every("android.sdk")
    assert_equal ["/b"], settings({ "ANDROID_HOME" => "", "ANDROID_SDK_ROOT" => "/b" }).every("android.sdk")
  end

  def test_an_empty_value_is_no_value
    found = settings({ "FLEDGE_RUNTIME_DIR" => "" })

    assert_equal [nil, nil, []], [found["runtime.dir"], found.variable("runtime.dir"), found.every("runtime.dir")]
  end

  # As Bundler reads a switch it takes from the environment.
  def test_a_switch_is_off_for_the_words_that_mean_no_and_on_for_any_other
    ["1", "true", "yes", "on", "nope", "00"].each do |word|
      assert settings({ "FLEDGE_RUNTIME_DIR_UNCHECKED" => word }).on?("runtime.unchecked"), word
    end
    ["", "0", "f", "false", "FALSE", "n", "no"].each do |word|
      refute settings({ "FLEDGE_RUNTIME_DIR_UNCHECKED" => word }).on?("runtime.unchecked"), word
    end
  end

  def test_a_setting_nothing_sets_has_its_default
    found = settings

    assert_equal "false", found["runtime.unchecked"]
    refute found.on?("runtime.unchecked")
    %w[runtime.dir runtime.mirror cache.home sign.command android.sdk android.ndk installer.time].each do |key|
      assert_nil found[key], key
    end
  end

  # mksquashfs reads SOURCE_DATE_EPOCH itself, so whether it is there at all
  # is what matters.
  def test_a_variable_set_to_nothing_is_still_set
    assert settings({ "SOURCE_DATE_EPOCH" => "" }).set?("installer.time")
    refute settings.set?("installer.time")
  end

  # One of its variables is enough for a setting to be set.
  def test_a_setting_of_several_variables_is_set_by_any_of_them
    assert settings({ "ANDROID_SDK_ROOT" => "/sdk" }).set?("android.sdk")
  end

  def test_the_signing_command_is_one_that_is_not_blank
    assert_equal "sign %1", settings({ "FLEDGE_SIGN_COMMAND" => "sign %1" }).sign_command
    assert_nil settings({ "FLEDGE_SIGN_COMMAND" => "  " }).sign_command
    assert_nil settings.sign_command
  end

  def test_what_a_build_is_handed_for_its_installers_and_for_android
    found = settings({ "SOURCE_DATE_EPOCH" => "1", "ANDROID_NDK_HOME" => "/ndk", "ANDROID_HOME" => "/sdk" })

    assert_equal({ timestamped: true, time: 1 }, found.installers)
    assert_equal({ ndk_places: Fledge::MobileExtensions::NDK::Places.new(folder: "/ndk", variable: "ANDROID_NDK_HOME", sdks: ["/sdk"]) }, found.android)
    assert_equal({ timestamped: false, time: Fledge::RepeatableTarGz::TIME }, settings.installers)
  end

  # An installer dated another way than the variable says would look right
  # and not be what was asked for.
  def test_a_source_date_epoch_that_is_no_time_is_refused
    ["yesterday", "-1", "1.5"].each do |value|
      error = assert_raises(Fledge::Error) { settings({ "SOURCE_DATE_EPOCH" => value }).installers }

      assert_equal "SOURCE_DATE_EPOCH is #{value.inspect}, which is not a number of seconds since 1970. Set it to one, such as " \
        "what git log -1 --format=%ct prints, or unset it.", error.message
    end
  end
end
