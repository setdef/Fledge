# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/entitled_app"
require_relative "support/made_profile"

# Fledge::Entitlements and its Grant: what a project's entitlements file
# comes to in the app that a build signs.
class EntitlementsTest < Minitest::Test
  MEMORY = "com.apple.security.cs.allow-unsigned-executable-memory"
  LIBRARIES = "com.apple.security.cs.disable-library-validation"
  CAMERA = "com.apple.security.device.camera"
  GROUPS = "com.apple.security.application-groups"

  # A certificate, by the team it says it is of.
  Certificate = Struct.new(:team, :der)

  def setup
    @dir = File.realpath(Dir.mktmpdir)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def grant(values, team: "ABCDE12345", kdl: EntitledApp::WINDOWED, **)
    app = EntitledApp.write(@dir, values, kdl:)
    Fledge::Entitlements::Grant.new(app, Fledge::Entitlements.of(app), certificate: Certificate.new(team, "mine"), **).check
  end

  # The provisioning profile of a build that signs with this test's
  # certificate, allowing +entitlements+.
  def profile(entitlements = {}, **)
    Fledge::ProvisioningProfile.of(MadeProfile.bytes(entitlements, certificates: ["mine"], **))
  end

  def refusal(...)
    assert_raises(Fledge::Error) { grant(...) }.message
  end

  def test_an_app_gets_fledges_two_and_those_of_its_file
    granted = grant({ CAMERA => true })

    assert_equal({ MEMORY => true, LIBRARIES => true, CAMERA => true }, granted.program)
    assert_equal({ MEMORY => true, LIBRARIES => true }, granted.code)
  end

  # A key that the file gives as false is in nothing of the app.
  def test_an_app_can_go_without_either_of_fledges_two
    granted = grant({ LIBRARIES => false, CAMERA => false })

    assert_equal [{ MEMORY => true }] * 2, [granted.program, granted.code]
    assert_empty grant({ LIBRARIES => false, MEMORY => false }).code
  end

  # An ad hoc or self-signed app's libraries have no team, so with library
  # validation macOS refuses to load its Ruby.
  def test_an_app_signed_with_no_team_needs_libraries_of_others
    assert_equal "app.entitlements turns #{LIBRARIES} off, and the identity in --sign has no team at Apple, so macOS wouldn't let the app " \
      "load its Ruby. Sign with an identity that Apple issued, or take that key out of the file.", refusal({ LIBRARIES => false }, team: nil)
    assert_empty grant({ MEMORY => false }, team: nil).code.except(LIBRARIES)
  end

  def test_the_team_and_the_identifier_are_filled_in_as_xcode_fills_them
    values = {
GROUPS => ["$(TeamIdentifierPrefix)com.example.shared", "$(AppIdentifierPrefix)$(CFBundleIdentifier)", "${CFBundleIdentifier}"],
"com.apple.security.nested" => { "a" => "$(CFBundleIdentifier)", "b" => 1 },
}
    program = grant(values).program

    assert_equal %w[ABCDE12345.com.example.shared ABCDE12345.com.example.CoolApp com.example.CoolApp], program.fetch(GROUPS)
    assert_equal({ "a" => "com.example.CoolApp", "b" => 1 }, program.fetch("com.apple.security.nested"))
  end

  def test_a_variable_that_cannot_be_filled_in_stops_the_build
    assert_includes refusal({ GROUPS => ["$(TeamIdentifierPrefix)a"] }, team: nil),
      "app.entitlements has #{GROUPS} ([\"$(TeamIdentifierPrefix)a\"]), and the identity in --sign has no team at Apple to fill $(TeamIdentifierPrefix) in with."
    assert_includes refusal({ GROUPS => ["$(PRODUCT_NAME)"] }), "app.entitlements has #{GROUPS} ([\"$(PRODUCT_NAME)\"]), which has a variable that fledge build doesn't fill in."
    assert_includes refusal({ GROUPS => ["$(CFBundleIdentifier)"] }, kdl: "kind \"console\"\n"), "the app has no identifier. Give it one in fledge.kdl"
  end

  def test_an_entitlement_that_needs_a_provisioning_profile_stops_the_build
    message = refusal({ "keychain-access-groups" => ["$(AppIdentifierPrefix)a", "ABCDE12345.b"], "com.apple.developer.healthkit" => true, CAMERA => true })

    assert_includes message, "Give the build one, with --provisioning-profile FILE, or take them out of the file."
    assert_includes message, "app.entitlements has com.apple.developer.healthkit, keychain-access-groups ([\"$(AppIdentifierPrefix)a\", \"TEAM.b\"]), which macOS allows only an app with a provisioning profile"
    assert grant({ "com.apple.developer.healthkit" => false, "com.apple.application-identifier" => "$(AppIdentifierPrefix)$(CFBundleIdentifier)" })
  end

  def test_a_console_app_has_no_place_for_a_provisioning_profile
    console = "kind \"console\"\nidentifier \"com.example.CoolApp\"\n"

    assert_includes refusal({ "com.apple.developer.healthkit" => true }, kdl: console),
      "Only a windowed app has a place for one: make the app windowed, or take it out of the file."
    assert_includes refusal({}, kdl: console, profile:), "--provisioning-profile is for a windowed app, whose bundle holds the profile"
  end

  def test_an_app_with_a_profile_gets_the_team_and_the_identifier_the_profile_gives
    values = { "keychain-access-groups" => ["$(AppIdentifierPrefix)shared"], GROUPS => ["$(TeamIdentifierPrefix)shared"] }
    allowing = profile({ "keychain-access-groups" => ["PREFIX1234.*"] }, application: "PREFIX1234.com.example.*")
    granted = grant(values, team: nil, profile: allowing)

    assert_equal ["PREFIX1234.com.example.CoolApp", "ABCDE12345", ["PREFIX1234.shared"], ["ABCDE12345.shared"]],
      granted.program.values_at("com.apple.application-identifier", "com.apple.developer.team-identifier", "keychain-access-groups", GROUPS)
    assert_equal [MEMORY, LIBRARIES], granted.code.keys
    assert_equal allowing.bytes, granted.profile
  end

  def test_the_problems_of_a_profile_stop_the_build
    assert_includes refusal({}, profile: profile(application: "ABCDE12345.com.example.Other")), "is for an app with another identifier than com.example.CoolApp"
  end

  def test_an_entitlement_the_profile_does_not_allow_stops_the_build
    wrong = {
"com.apple.developer.healthkit" => true,
"keychain-access-groups" => ["$(AppIdentifierPrefix)a", "OTHERTEAM1.b"],
"com.apple.application-identifier" => "$(AppIdentifierPrefix)another",
CAMERA => true,
}
    message = refusal(wrong, profile: profile({ "keychain-access-groups" => ["ABCDE12345.*"] }))

    assert_equal [
      "app.entitlements has com.apple.application-identifier (\"$(AppIdentifierPrefix)another\")",
      "app.entitlements has com.apple.developer.healthkit",
      "app.entitlements has keychain-access-groups ([\"$(AppIdentifierPrefix)a\", \"TEAM.b\"])",
],
      message.lines.map { |line| line[/.*(?=, which the provisioning profile doesn't allow, so macOS wouldn't open the app)/] }.sort
    refute_match(/ABCDE12345|OTHERTEAM1/, message)
  end

  def test_an_app_with_a_profile_that_lists_macs_opens_on_those_alone
    listed = profile(macs: ["00006000-0000000000000000"])

    assert_equal ["The provisioning profile lists the Macs that the app may run on, so the app opens on those Macs alone."],
      grant({}, profile: listed).notes
    assert_empty grant({}, profile:).notes
    assert_equal "The provisioning profile lists the Macs that the app may run on, and --notarize is for an app that you hand out. " \
      "Give the build a profile for apps that are handed out, such as a Developer ID profile, or take --notarize out.",
      refusal({}, profile: listed, notarized: true)
    assert_empty grant({}, profile:, notarized: true).notes
  end

  # macOS ends an app that uses the microphone or the camera with no
  # sentence in its Info.plist that says why.
  def test_an_app_allowed_a_device_without_its_description_is_told_that_macos_will_end_it
    both = { "com.apple.security.device.audio-input" => true, CAMERA => true }

    assert_equal [
      "app.entitlements has com.apple.security.device.audio-input, and the app's Info.plist has no NSMicrophoneUsageDescription, so macOS will end " \
        "the app when it uses the microphone. Add that key, with the sentence macOS shows the person, to the list that fledge.kdl's macos { info-plist } names.",
      "app.entitlements has #{CAMERA}, and the app's Info.plist has no NSCameraUsageDescription, so macOS will end " \
        "the app when it uses the camera. Add that key, with the sentence macOS shows the person, to the list that fledge.kdl's macos { info-plist } names.",
    ], grant(both).notes
    described = { "NSMicrophoneUsageDescription" => "Records.", "NSCameraUsageDescription" => "Films." }
    assert_empty grant(both, project_keys: described).notes
    assert_empty grant({ CAMERA => false }).notes
    assert_empty grant(both, kdl: "kind \"console\"\n").notes, "a console app has no Info.plist"
  end

  # One file serves a development build and a distribution build.
  PUSH = "com.apple.developer.aps-environment"
  ICLOUD = "com.apple.developer.icloud-container-environment"
  CONTAINERS = "com.apple.developer.icloud-container-identifiers"

  def test_the_profile_decides_which_environment_push_notifications_are_in
    same = grant({ PUSH => "development" }, profile: profile({ PUSH => "development" }))
    other = grant({ PUSH => "development" }, profile: profile({ PUSH => "production" }))

    assert_equal ["development", []], [same.program[PUSH], same.notes]
    assert_equal "production", other.program[PUSH]
    assert_equal ["The app's #{PUSH} is production, as the provisioning profile has it; app.entitlements has #{PUSH} (\"development\")."], other.notes
    assert_nil grant({}, profile: profile({ PUSH => "production" })).program[PUSH], "an app that asks for none has none"
    assert_includes refusal({ PUSH => "development" }, profile:), "app.entitlements has #{PUSH} (\"development\"), which the provisioning profile doesn't allow"
    assert_includes refusal({ PUSH => "development" }, profile: profile({ PUSH => "a secret" })), "which the provisioning profile doesn't allow"
  end

  def test_the_profile_decides_which_environment_icloud_is_in_unless_it_allows_both
    containers = { CONTAINERS => ["iCloud.com.example.CoolApp"] }
    given = lambda do |file, allowed|
      granted = grant(containers.merge(file), profile: profile({ CONTAINERS => ["iCloud.com.example.CoolApp"], **allowed }))
      [granted.program[ICLOUD], granted.notes]
    end
    both = { ICLOUD => %w[Development Production] }
    unsettled = "Neither app.entitlements nor the provisioning profile settles which environment the app's iCloud containers are in. " \
      "Write #{ICLOUD} in app.entitlements, as Development or Production."

    assert_equal ["Development", []], given.call({ ICLOUD => "Development" }, both)
    assert_equal ["Production", ["The app's #{ICLOUD} is Production, as the provisioning profile has it; app.entitlements has #{ICLOUD} (\"Development\")."]],
      given.call({ ICLOUD => "Development" }, { ICLOUD => ["Production"] })
    assert_equal ["Production", ["The app's #{ICLOUD} is Production, as the provisioning profile has it; app.entitlements doesn't have it."]],
      given.call({}, { ICLOUD => "Production" })
    [both, {}].each { |allowed| assert_equal [nil, [unsettled]], given.call({}, allowed) }
    assert_equal [nil, []], given.call({ ICLOUD => false }, { ICLOUD => "Production" })
  end

  def test_a_console_app_in_the_sandbox_stops_the_build
    assert_includes refusal({ "com.apple.security.app-sandbox" => true }, kdl: "kind \"console\"\n"),
      "app.entitlements has com.apple.security.app-sandbox, and macOS ends a console app in the App Sandbox as it starts"
    assert grant({ "com.apple.security.app-sandbox" => true })
  end

  # A bundle's program is its own. In a console app's folder each program
  # the project lists is the app's.
  def test_each_program_of_a_console_app_has_the_apps_entitlements
    File.write(File.join(@dir, "other.rb"), "puts 2\n")

    assert_empty grant({ CAMERA => true }).programs
    assert_equal %w[one two], grant({ CAMERA => true }, kdl: "program \"main.rb\" name=\"one\" kind=\"console\"\nprogram \"other.rb\" name=\"two\" kind=\"console\"\n").programs
  end

  def test_a_notarized_app_goes_without_the_entitlement_of_a_debugger
    values = { Fledge::Entitlements::DEBUGGED => true }
    notarized = grant(values, notarized: true)

    refute_includes notarized.program, Fledge::Entitlements::DEBUGGED
    assert_equal ["Left com.apple.security.get-task-allow out of the app, since Apple notarizes no app that has it."], notarized.notes
    assert_equal [true, []], [grant(values).program[Fledge::Entitlements::DEBUGGED], grant(values).notes]
  end

  def test_an_unsigned_build_names_what_the_app_goes_without
    app = EntitledApp.write(@dir, { CAMERA => true, MEMORY => false })

    assert_equal "No identity signs the app, so it has none of the entitlements in app.entitlements: #{CAMERA}. To have them, sign it on a Mac, with --sign IDENTITY.",
      Fledge::Entitlements.of(app).unsigned
    assert_nil Fledge::Entitlements.of(EntitledApp.write(@dir, { MEMORY => false })).unsigned
  end

  def test_a_file_that_is_missing_or_unreadable_stops_the_build
    app = EntitledApp.write(@dir, "not a list")
    message = assert_raises(Fledge::Error) { Fledge::Entitlements.of(app) }.message
    assert_equal "fledge.kdl's entitlements takes a property list in XML, as Xcode writes one, and fledge can't read app.entitlements: " \
      "it has no dictionary at its top. On a Mac, plutil -lint checks one, and plutil -convert xml1 turns a binary one into XML.", message

    FileUtils.rm(File.join(@dir, EntitledApp::FILE))
    message = assert_raises(Fledge::Error) { Fledge::Entitlements.of(app) }.message
    assert_equal "fledge.kdl: macos: entitlements names app.entitlements, and the project has no such file. Make it, or correct the path.", message
  end

  # A key is printed in messages, so it can hold nothing a terminal acts on.
  def test_a_key_that_is_no_name_stops_the_build
    app = EntitledApp.write(@dir, { "a\e[2J" => true })

    refute_includes assert_raises(Fledge::Error) { Fledge::Entitlements.of(app) }.message, "\e"
  end

  def test_a_project_with_no_file_asks_for_nothing
    File.write(File.join(@dir, "main.rb"), "puts 1\n")

    assert_predicate Fledge::Entitlements.of(Fledge::App.at(@dir)), :none?
  end
end
