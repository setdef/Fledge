# frozen_string_literal: true

require_relative "test_helper"

class NpmVersionTest < Minitest::Test
  def test_a_version_takes_npms_form
    {
      "1.2.3" => "1.2.3",
      "1.02" => "1.2.0",
      "2" => "2.0.0",
      "2.0.0-beta.1" => "2.0.0-beta.1",
      "2.0.0.pre.beta.1" => "2.0.0-beta.1",
      "2.0.0.pre" => "2.0.0-pre",
      "2.0.0.beta1" => "2.0.0-beta1",
      "1.0.0-01" => "1.0.0-1",
      "1.0.0-nightly-2" => "1.0.0-nightly-2",
    }.each { |version, written| assert_equal written, Fledge::Packages::NpmVersion.of(version), version }
  end

  def test_a_version_npm_cannot_take_has_no_form
    ["1.2.3.4", "1.0.0+build.1", "v1.0.0", "1.0.0-", "1.0.0-a..b", "1.0.0 "].each do |version|
      assert_nil Fledge::Packages::NpmVersion.of(version), version
    end
  end

  def test_a_number_of_several_digits_and_a_prerelease_of_several_characters_are_kept
    {
      "10.20.30" => "10.20.30",
      "1.0.0-a.bc" => "1.0.0-a.bc",
      "1.0.0-1a" => "1.0.0-1a",
    }.each { |version, written| assert_equal written, Fledge::Packages::NpmVersion.of(version), version }
  end
end
