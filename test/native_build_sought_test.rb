# frozen_string_literal: true

require_relative "test_helper"

# What Fledge::NativeBuild::Sought says of the libraries that a gem's
# extconf.rb looked for in a build for another platform, and didn't find.
class NativeBuildSoughtTest < Minitest::Test
  WINDOWS = Fledge::Platform.find("x64-mingw-ucrt")

  def sought(*lines) = Fledge::NativeBuild::Sought.new(lines)

  # What the warning names, when there is one.
  def named(*lines)
    sought(*lines).warnings("nokogiri 1.19.7", WINDOWS).first.to_s[/without (.*), which its extconf\.rb looked for and didn't find\./, 1]
  end

  # Such a gem compiles without a feature, which nobody would learn of.
  def test_a_gem_that_compiled_without_a_library_it_looked_for_gets_a_warning_that_names_it
    warnings = sought("missed library lzma", "found library z", "missed library iconv", "missed library lzma").warnings("nokogiri 1.19.7", WINDOWS)

    assert_equal 1, warnings.size
    assert_includes warnings.first, "nokogiri 1.19.7 was compiled for x64-mingw-ucrt without lzma and iconv, which its extconf.rb looked for and didn't find."
  end

  # An extconf.rb looks for a library in one place after another, for one
  # function of it after another, or by the name of its file.
  def test_a_library_that_was_found_in_the_end_is_not_missing
    found = sought("missed library ssl", "missed library libcrypto", "found library ssl", "found library crypto")

    assert_empty found.warnings("puma 8.2.0", WINDOWS)
    assert_empty found.advice(WINDOWS)
  end

  def test_a_header_or_a_package_that_was_not_found_is_named_too
    assert_equal "libpq-fe.h and vips", named("missed header libpq-fe.h", "found header ruby.h", "missed package vips")
  end

  # A library and its header are one thing to install.
  def test_a_library_and_its_header_are_named_once
    assert_equal "lzma", named("missed library lzma", "missed library liblzma", "missed header lzma.h")
  end

  # An extconf.rb that finds no package looks for the libraries themselves.
  def test_a_package_whose_library_was_found_without_pkg_config_is_not_missing
    assert_nil named("missed package openssl", "found library crypto", "found library ssl")
  end

  # ffi looks for libffi, and compiles the one in its own folder.
  def test_a_library_whose_source_the_gem_carries_is_not_missing
    ffi = sought("missed package libffi", "missed header ffi.h", "missed library z")

    warnings = ffi.warnings("ffi 1.17.4", WINDOWS, files: ["ext/ffi_c/libffi/configure", "lib/ffi.rb"])

    assert_includes warnings.first, "without z, which"
  end

  # nio4r looks for the headers by which each system waits for a socket.
  def test_a_header_of_another_system_is_no_missing_library
    assert_nil named("missed header sys/event.h", "missed header linux/io_uring.h", "missed header port.h", "missed header windows.h", "missed header execinfo.h")
  end

  def test_a_gem_that_did_not_compile_is_told_of_what_it_looked_for
    assert_equal [
      "Its extconf.rb looked for pq and didn't find it. fledge gives a gem compiled for x64-mingw-ucrt no library of this computer's, " \
        "which couldn't load there.",
    ], sought("missed library pq").advice(WINDOWS)
    assert_includes sought("missed library z", "missed library ssh2", "missed library pq").advice(WINDOWS).first, "looked for z, ssh2 and pq and didn't find them."
  end
end
