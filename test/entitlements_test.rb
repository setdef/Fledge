# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/entitled_app"

# Fledge::Entitlements and its Grant: what a project's entitlements file
# comes to in the app that a build signs.
class EntitlementsTest < Minitest::Test
  MEMORY = "com.apple.security.cs.allow-unsigned-executable-memory"
  LIBRARIES = "com.apple.security.cs.disable-library-validation"
  CAMERA = "com.apple.security.device.camera"
  GROUPS = "com.apple.security.application-groups"

  # A certificate, by the team it says it is of.
  Certificate = Struct.new(:team)

  def setup
    @dir = File.realpath(Dir.mktmpdir)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def grant(values, team: "ABCDE12345", kdl: EntitledApp::WINDOWED, **)
    app = EntitledApp.write(@dir, values, kdl:)
    Fledge::Entitlements::Grant.new(app, Fledge::Entitlements.of(app), certificate: Certificate.new(team), **).check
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
      "app.entitlements has $(TeamIdentifierPrefix) in #{GROUPS} ([\"$(TeamIdentifierPrefix)a\"]), and the identity in --sign has no team at Apple to fill it in with."
    assert_includes refusal({ GROUPS => ["$(PRODUCT_NAME)"] }), "app.entitlements has a variable in #{GROUPS} ([\"$(PRODUCT_NAME)\"]) that fledge build doesn't fill in."
    assert_includes refusal({ GROUPS => ["$(CFBundleIdentifier)"] }, kdl: "kind \"console\"\n"), "the app has no identifier. Give it one in fledge.kdl"
  end

  def test_an_entitlement_that_needs_a_provisioning_profile_stops_the_build
    message = refusal({ "keychain-access-groups" => ["$(AppIdentifierPrefix)a", "ABCDE12345.b"], "com.apple.developer.healthkit" => true, CAMERA => true })

    assert_includes message, "app.entitlements has com.apple.developer.healthkit, keychain-access-groups ([\"$(AppIdentifierPrefix)a\", \"TEAM.b\"]), which macOS allows only an app with a provisioning profile"
    assert grant({ "com.apple.developer.healthkit" => false, "com.apple.application-identifier" => "$(AppIdentifierPrefix)$(CFBundleIdentifier)" })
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
