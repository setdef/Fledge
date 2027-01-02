# frozen_string_literal: true

require_relative "test_helper"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

# What examples/phone_extension gives an extconf.rb to learn its phone by, run
# with this Ruby's mkmf for each phone, and for a desktop. RbConfig is set to
# what each one's Ruby has, and the compiler is a stand-in that defines Apple's
# macros as clang does for the options Fledge gives it
# (Fledge::MobileExtensions::IOSTriple).
# test/integration/mobile_extensions_build_test.rb has the real compilers.
class PhoneExtensionExampleTest < Minitest::Test
  PHONE = File.expand_path("../examples/phone_extension/phone.rb", __dir__)

  # Answers a preprocessor's command line: the lines of the source, given
  # last, whose condition is true.
  PREPROCESSOR = <<~'RUBY'
    options = ARGV.join(" ")
    exit 1 if options.include?("no-apple-headers")
    macros = { "TARGET_OS_IOS" => options.match?(/-m(iphoneos|ios-simulator)-version-min=/), "TARGET_OS_SIMULATOR" => options.include?("-mios-simulator-version-min=") }
    puts File.read(ARGV.last)[/^#if (\w+)\n/] && macros.fetch($1) ? "yes" : "no"
  RUBY

  def test_an_extconf_knows_each_phone_and_that_a_desktop_is_none
    phones = {
      ["arm64-darwin", flags("arm64-apple-ios15.0")] => "iphone",
      ["arm64-darwin", flags("arm64-apple-ios15.0-simulator")] => "simulator",
      ["aarch64-linux-android", "no-apple-headers"] => "arm64-v8a",
      ["x86_64-linux-android", "no-apple-headers"] => "x86_64",
      ["arm64-darwin", ""] => nil,
      ["x86_64-linux", "no-apple-headers"] => nil,
      ["x64-mingw-ucrt", "no-apple-headers"] => nil,
    }

    assert_equal phones.values, answers(phones.keys)
  end

  private def flags(triple) = Fledge::MobileExtensions::IOSTriple.parse(triple).clang_flags.join(" ")

  # What the extconf.rb answers where RbConfig has each of +computers+, an
  # architecture and the compiler's options. mkmf fails a script that makes no
  # Makefile, so the script leaves before it can.
  private def answers(computers)
    Dir.mktmpdir do |dir|
      preprocessor = File.join(dir, "preprocessor.rb")
      File.write(preprocessor, PREPROCESSOR)
      File.write(File.join(dir, "extconf.rb"), <<~RUBY)
        load #{PHONE.dump}
        found = #{computers.inspect}.map do |arch, options|
          RbConfig::CONFIG.update("arch" => arch, "CPP" => "#{RbConfig.ruby} #{preprocessor} \#{options}")
          phone
        end
        require "json"
        File.write("found.json", JSON.generate(found))
        exit!(0)
      RUBY
      output, status = Open3.capture2e({ "RUBYOPT" => nil }, RbConfig.ruby, "-rmkmf", "extconf.rb", chdir: dir)
      assert_predicate status, :success?, output
      JSON.parse(File.read(File.join(dir, "found.json")))
    end
  end
end
