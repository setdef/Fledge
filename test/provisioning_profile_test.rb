# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/made_profile"

# Fledge::ProvisioningProfile, against profiles made for the test, since a
# real one is somebody's.
class ProvisioningProfileTest < Minitest::Test
  Certificate = Struct.new(:der)

  def profile(...)
    Fledge::ProvisioningProfile.of(MadeProfile.bytes(...))
  end

  def problems(made, identifier: "com.example.CoolApp", der: "mine".b)
    made.problems(identifier, Certificate.new(der))
  end

  def test_a_profile_gives_the_team_and_the_identifier_of_the_app
    made = profile(application: "PREFIX1234.com.example.*")

    assert_equal %w[PREFIX1234 ABCDE12345], [made.prefix, made.team]
    assert_equal({ "com.apple.application-identifier" => "PREFIX1234.com.example.CoolApp", "com.apple.developer.team-identifier" => "ABCDE12345" },
      made.identifiers("com.example.CoolApp"))
  end

  def test_an_app_the_profile_is_for_has_no_problem
    ["ABCDE12345.com.example.CoolApp", "ABCDE12345.com.example.*", "ABCDE12345.*"].each do |application|
      assert_empty problems(profile(application:, certificates: ["other", "mine"])), application
    end
  end

  def test_an_expired_profile_another_apps_and_another_certificates_are_refused
    made = profile(application: "ABCDE12345.com.example.Other", expires: Time.now - 60, certificates: ["other"])

    said = problems(made)
    assert_equal 3, said.size
    assert_equal "The provisioning profile has expired. Make one that is valid, and give the build its file.", said[0]
    assert_equal "The provisioning profile is for an app with another identifier than com.example.CoolApp, which fledge.kdl gives this one. " \
      "Make a profile for com.example.CoolApp, or correct the identifier.", said[1]
    assert_includes said[2], "The provisioning profile doesn't list the certificate that --sign signs with"
    assert_equal 1, problems(profile, der: nil).size, "an ad hoc signature has no certificate"
    refute_match(/ABCDE12345|Other|#{MadeProfile::NAME}/o, said.join)
  end

  def test_an_app_may_have_what_the_profiles_wildcards_and_lists_cover
    made = profile({ "groups" => ["ABCDE12345.*", "com.apple.token"], "services" => "*", "flag" => true, "one" => "a", "nested" => { "a" => 1 } })
    {
      ["groups", %w[ABCDE12345.a com.apple.token]] => true,
      ["groups", %w[ABCDE12345.a OTHER.b]] => false,
      ["services", %w[CloudKit]] => true,
      ["flag", true] => true,
      ["flag", "true"] => false,
      ["one", "a"] => true,
      ["one", "ab"] => false,
      ["nested", { "a" => 1 }] => true,
      ["absent", true] => false,
      ["absent", nil] => false,
    }.each { |(name, value), allowed| assert_equal allowed, made.allows?(name, value), [name, value].inspect }
  end

  def test_a_value_is_the_only_one_or_none
    made = profile({ "one" => "a", "listed" => %w[a], "two" => %w[a b] })

    assert_equal ["a", "a", nil, nil], %w[one listed two absent].map { |name| made.only(name) }
  end

  # The file is input that nobody vouches for: what isn't a Mac app's
  # profile, whole, is refused in one way, without a word of it.
  def test_what_is_no_mac_apps_profile_is_refused
    whole = MadeProfile.bytes
    damaged = whole.sub("Secret".b, "Public".b)
    refute_equal whole, damaged
    phone = Fledge::PropertyList.dump({ "ExpirationDate" => Time.now, "Entitlements" => { "application-identifier" => "ABCDE12345.a" } })
    undated = Fledge::PropertyList.dump({ "Entitlements" => { "com.apple.application-identifier" => "A.b", "com.apple.developer.team-identifier" => "A" } })

    ["", "hello", whole[0, 400], damaged, *["not a list", phone, undated, Fledge::PropertyList.dump({ "a" => 1 })].map { |text| MadeProfile.signed(text) }].each do |bytes|
      error = assert_raises(Fledge::Error) { Fledge::ProvisioningProfile.of(bytes) }
      assert_equal Fledge::ProvisioningProfile::NOT_ONE, error.message
    end
  end

  # A development profile lists the Macs registered for it, and a profile for
  # apps that are handed out lists none (Apple's TN3125).
  def test_a_profile_may_list_the_macs_the_app_may_run_on
    assert_predicate profile(macs: ["00006000-0000000000000000"]), :lists_macs?
    refute_predicate profile, :lists_macs?
    refute_predicate Fledge::ProvisioningProfile::None.new, :lists_macs?
  end

  # Ruby's error would end in a backtrace with the path, which is the
  # developer's and can hold the profile's name.
  def test_a_file_that_cannot_be_read_is_refused_without_its_path
    denied = -> (path) { raise Errno::EACCES, path }

    error = assert_raises(Fledge::Error) { Fledge::ProvisioningProfile.at(File.join(__dir__, "test_helper.rb"), read: denied) }

    assert_equal "--provisioning-profile takes a file that fledge can read, and it can't read the one you gave. Check its permissions.", error.message
  end

  def test_a_file_that_is_not_there_is_refused
    error = assert_raises(Fledge::Error) { Fledge::ProvisioningProfile.at("no/such.provisionprofile") }

    assert_equal "--provisioning-profile takes the path of a file, and there is none at the path you gave.", error.message
  end
end
