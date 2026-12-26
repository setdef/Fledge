# frozen_string_literal: true

require_relative "test_helper"

# How an extconf.rb learns which phone it compiles for, as the test gem
# sdl_demo does (test/fixtures/sdl_phone/gems/sdl_demo/ext/sdl_demo/extconf.rb):
# on Android from RbConfig, and on iOS from the compiler, whose macros in
# Apple's TargetConditionals.h say so, since the phone's RbConfig is a Mac's
# there. The words that aim the compiler are Fledge's to change. The compiler
# here is a stand-in, which defines the macros that clang does for the words
# Fledge gives it; test/integration/mobile_extensions_build_test.rb asks the
# real ones.
class SdlDemoPhoneTargetTest < Minitest::Test
  EXTCONF = File.expand_path("fixtures/sdl_phone/gems/sdl_demo/ext/sdl_demo/extconf.rb", __dir__)

  { "arm64-apple-ios15.0" => "ios-arm64", "arm64-apple-ios15.0-simulator" => "ios-arm64-simulator" }.each do |triple, target|
    define_method("test_the_compiler_of_#{target.tr('-', '_')}_says_so") do
      flags = Fledge::MobileExtensions::IOSTriple.parse(triple).clang_flags

      assert_equal target, phone_target("arm64-darwin", flags)
    end
  end

  def test_an_android_phones_ruby_says_which_it_is
    assert_equal %w[arm64-v8a x86_64], %w[aarch64-linux-android x86_64-linux-android].map { |arch| phone_target(arch) }
  end

  def test_a_desktop_is_no_phone
    assert_equal [nil, nil, nil], %w[arm64-darwin x86_64-linux aarch64-linux].map { |arch| phone_target(arch) }
  end

  # What the extconf.rb's phone_target answers for a Ruby whose
  # architecture is +arch+, and a compiler given +flags+.
  private def phone_target(arch, flags = [])
    macros = { "TARGET_OS_IOS" => flags.grep(/\A-m(?:iphoneos|ios-simulator)-version-min=/).any?, "TARGET_OS_SIMULATOR" => flags.grep(/\A-mios-simulator-/).any? }
    config = Module.new.tap { |rb_config| rb_config.const_set(:CONFIG, { "arch" => arch, "CC" => "clang #{flags.join(' ')}" }) }
    space = Module.new.tap { |extconf| extconf.const_set(:RbConfig, config) }
    space.define_singleton_method(:egrep_cpp) { |pattern, source| preprocessed(source, macros).match?(pattern) }
    space.define_singleton_method(:preprocessed) do |source, defined|
      header, condition, text = source.match(/\A#include <(.+)>\n#if (\w+)\n(.*)#endif\n\z/m).captures
      (header == "TargetConditionals.h" && defined.fetch(condition)) ? text : ""
    end
    space.module_eval("#{File.read(EXTCONF)[/^def phone_target$.*?^end$/m]}\nmodule_function :phone_target", EXTCONF)
    space.phone_target
  end
end
