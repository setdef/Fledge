# frozen_string_literal: true

require_relative "test_helper"

# What a .deb and an .rpm share of an app (Fledge::LinuxPackage).
# test/deb_test.rb and test/deb_commands_test.rb cover the layouts, as a
# .deb has them.
class LinuxPackageTest < Minitest::Test
  def test_a_prerelease_keeps_its_spelling_after_a_tilde_so_it_sorts_before_its_release
    assert_equal "2.10.3~beta.1", Fledge::LinuxPackage.version("2.10.3-beta.1")
    assert_equal "1.2.3~rc1", Fledge::LinuxPackage.version("1.2.3-rc1")
    assert_equal "1.2.3~pre.4", Fledge::LinuxPackage.version("1.2.3-pre.4")
    assert_equal "1.2.3~beta.2", Fledge::LinuxPackage.version("1.2.3.beta.2")
    assert_equal "1.2.3", Fledge::LinuxPackage.version("1.2.3")
  end

  # RubyGems reads a hyphen before a digit as the start of a prerelease too,
  # so 1.2.3-1 sorts before 1.2.3, not after it as 1.2.3.1 would.
  def test_a_numeric_prerelease_after_a_hyphen_still_sorts_before_its_release
    assert_equal "1.2.3~pre.1", Fledge::LinuxPackage.version("1.2.3-1")
    assert_equal "1.2.3~alpha.1", Fledge::LinuxPackage.version("1.2.3-alpha-1")
  end
end
