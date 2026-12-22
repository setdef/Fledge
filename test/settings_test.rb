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
    ["1", "true", "yes", "on"].each do |word|
      assert settings({ "FLEDGE_RUNTIME_DIR_UNCHECKED" => word }).on?("runtime.unchecked"), word
    end
    ["", "0", "f", "false", "FALSE", "n", "no"].each do |word|
      refute settings({ "FLEDGE_RUNTIME_DIR_UNCHECKED" => word }).on?("runtime.unchecked"), word
    end
  end

  def test_a_setting_nothing_sets_has_its_default
    found = settings

    refute found.on?("runtime.unchecked")
    %w[runtime.dir runtime.mirror cache.home sign.command android.sdk android.ndk appimage.timestamp].each do |key|
      assert_nil found[key], key
    end
  end

  # mksquashfs reads SOURCE_DATE_EPOCH itself, so whether it is there at all
  # is what matters.
  def test_a_variable_set_to_nothing_is_still_set
    assert settings({ "SOURCE_DATE_EPOCH" => "" }).set?("appimage.timestamp")
    refute settings.set?("appimage.timestamp")
  end
end
