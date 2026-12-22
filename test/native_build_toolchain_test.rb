# frozen_string_literal: true

require_relative "test_helper"

class NativeBuildToolchainTest < Minitest::Test
  RUBY = RbConfig.ruby.shellescape

  def missing(compiler: RUBY, make: RUBY) = Fledge::NativeBuild::Toolchain.missing(compiler:, make:)

  def advice(platform, missing = ["make"]) = Fledge::NativeBuild::Toolchain.advice(missing, Fledge::Platform.find(platform))

  def test_a_computer_whose_compiler_and_make_run_lacks_nothing
    assert_empty missing
  end

  def test_a_program_that_is_not_there_is_missing
    assert_equal ["C compiler (no-such-compiler)", "no-such-make"], missing(compiler: "no-such-compiler", make: "no-such-make")
  end

  # macOS has a program in a compiler's place that fails until Xcode's
  # command line tools are installed.
  def test_a_program_that_fails_is_missing
    failing = "#{RUBY} -e exit(1) --"

    assert_equal ["C compiler (#{failing})"], missing(compiler: failing)
  end

  def test_nothing_is_said_of_a_computer_that_lacks_nothing
    assert_nil advice("x86_64-linux", [])
  end

  def test_each_system_is_told_how_to_install_them
    assert_equal "This computer has no C compiler (clang) and no make, which compiling a gem's extension needs. Install Xcode's " \
      "command line tools, which have both, with xcode-select --install, then build again.",
      advice("arm64-darwin", ["C compiler (clang)", "make"])
    assert_includes advice("x86_64-linux"), "apt-get install build-essential on Debian and Ubuntu, or dnf install gcc make on Fedora"
    assert_includes advice("aarch64-linux-musl"), "apk add build-base on Alpine"
    assert_includes advice("x64-mingw-ucrt"), "pacman -S make mingw-w64-ucrt-x86_64-toolchain"
    assert_includes advice("aarch64-mingw-ucrt"), "pacman -S make mingw-w64-clang-aarch64-toolchain"
  end

  # A compiler or make is run for its version, which each answers without
  # doing anything else.
  def test_a_program_is_asked_for_its_version
    asked = "#{RUBY} -e 'exit(ARGV == [\"--version\"])' --"

    assert_empty missing(compiler: asked, make: asked)
  end
end
