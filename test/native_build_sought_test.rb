# frozen_string_literal: true

require_relative "test_helper"

# What Fledge::NativeBuild::Sought says of the libraries that a gem's
# extconf.rb looked for in a build for another platform, and didn't find.
class NativeBuildSoughtTest < Minitest::Test
  WINDOWS = Fledge::Platform.find("x64-mingw-ucrt")

  def sought(*lines) = Fledge::NativeBuild::Sought.new(lines)

  # Such a gem compiles without a feature, which nobody would learn of.
  def test_a_gem_that_compiled_without_a_library_it_looked_for_gets_a_warning_that_names_it
    warnings = sought("missed lzma", "found z", "missed iconv", "missed lzma").warnings("nokogiri 1.19.7", WINDOWS)

    assert_equal 1, warnings.size
    assert_includes warnings.first, "nokogiri 1.19.7 was compiled for x64-mingw-ucrt without lzma and iconv, which its extconf.rb looked for and didn't find."
  end

  # An extconf.rb looks for a library in one place after another, or for one
  # function of it after another.
  def test_a_library_that_was_found_in_the_end_is_not_missing
    found = sought("missed ssl", "found ssl")

    assert_empty found.warnings("puma 8.2.0", WINDOWS)
    assert_empty found.advice(WINDOWS)
  end

  def test_a_gem_that_did_not_compile_is_told_of_what_it_looked_for
    assert_equal [
"Its extconf.rb looked for pq and didn't find it. fledge gives a gem compiled for x64-mingw-ucrt no library of this computer's, " \
  "which couldn't load there.",
], sought("missed pq").advice(WINDOWS)
    assert_includes sought("missed z", "missed ssh2", "missed pq").advice(WINDOWS).first, "looked for z, ssh2 and pq and didn't find them."
  end
end
