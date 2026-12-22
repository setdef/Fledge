# frozen_string_literal: true

require_relative "test_helper"

class PythonVersionTest < Minitest::Test
  def test_a_version_takes_pypis_form
    {
      "1.2.3" => "1.2.3",
      "1.02" => "1.2",
      "2.0.0-beta.1" => "2.0.0b1",
      "2.0.0.pre.beta.1" => "2.0.0b1",
      "1.0.0-alpha" => "1.0.0a0",
      "1.0.0.a2" => "1.0.0a2",
      "1.0.0-rc.2" => "1.0.0rc2",
      "1.0.0.pre.3" => "1.0.0rc3",
      "1.0.0.preview1" => "1.0.0rc1",
      "1.0.0.post1" => "1.0.0.post1",
      "1.0.0-dev.4" => "1.0.0.dev4",
    }.each { |version, written| assert_equal written, Fledge::Packages::PythonVersion.of(version), version }
  end

  # PEP 440 reads 1.0.0-1 as a post release, after 1.0.0, where Semantic
  # Versioning and RubyGems read a prerelease.
  def test_a_version_pypi_would_read_otherwise_or_not_at_all_has_no_form
    ["1.0.0-1", "1.0.0-nightly", "1.0.0+build.1", "1.0.0-beta.1.2", "1.0.0 "].each do |version|
      assert_nil Fledge::Packages::PythonVersion.of(version), version
    end
  end

  def test_a_prerelease_or_post_release_is_read_with_no_separator_and_a_number_of_several_digits
    {
      "10.20" => "10.20",
      "1.0.0rc12" => "1.0.0rc12",
      "1.0.0b2" => "1.0.0b2",
      "1.0.0-c3" => "1.0.0rc3",
      "1.0.0post12" => "1.0.0.post12",
    }.each { |version, written| assert_equal written, Fledge::Packages::PythonVersion.of(version), version }
  end
end
