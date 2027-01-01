# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/entitled_app"
require_relative "support/recorded_commands"
require "open3"
require "stringio"

# Fledge::Signing: which files each system's signer signs, and
# how. test/integration/built_app_test.rb signs whole apps with the identity
# FLEDGE_TEST_SIGN_IDENTITY names: "-", ad hoc, on any Mac, and in CI a
# self-signed certificate it makes on macOS and Windows.
class SigningTest < Minitest::Test
  include RecordedCommands

  MAC = Fledge::Platform.find("arm64-darwin")
  WINDOWS = Fledge::Platform.find("x64-mingw-ucrt")
  THUMBPRINT = "0123456789ABCDEF0123456789ABCDEF01234567"

  def test_no_identity_means_no_signing
    assert_nil Fledge::Signing.for(MAC, nil)
    assert_nil Fledge::Signing.for(Fledge::Platform.find("x86_64-linux"), nil)
  end

  def test_linux_has_nothing_for_fledge_to_sign_with
    error = assert_raises(Fledge::Error) { Fledge::Signing.for(Fledge::Platform.find("x86_64-linux"), "me") }
    assert_equal "--sign signs apps for macOS and Windows; a Linux app carries no signature for its system to check, " \
      "so build it without --sign", error.message
  end

  def test_a_mac_signs_with_the_identity_as_codesign_names_it
    assert_instance_of Fledge::MacSigning, Fledge::Signing.for(MAC, "Developer ID Application: Example (ABCDE12345)")
  end

  # --notarize gives the Mac's signer a notary for the keychain
  # profile it names, which a signer without it lacks.
  def test_a_mac_signer_carries_the_notary_notarize_names
    log = StringIO.new
    signing = Fledge::Signing.for(MAC, "Developer ID Application: Example (ABCDE12345)", notarize: "fledge-notary", log:)

    assert_equal "fledge-notary", signing.notary.profile
    assert_nil Fledge::Signing.for(MAC, "Developer ID Application: Example (ABCDE12345)").notary
  end

  def test_windows_signs_with_a_certificates_thumbprint
    assert_instance_of Fledge::WindowsSigning, Fledge::Signing.for(WINDOWS, THUMBPRINT.downcase, env: {})

    error = assert_raises(Fledge::Error) { Fledge::Signing.for(WINDOWS, "Example, Inc.", env: {}) }
    assert_includes error.message, "takes the SHA-1 thumbprint of a code signing certificate"
  end

  # Every compiled file of the system's own format, by its first bytes,
  # whatever its name, and never through a symbolic link, which points at
  # a file signed where it is.
  def test_code_files_are_found_by_their_first_bytes
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "lib/ruby"))
      File.binwrite(File.join(dir, "lib/ruby/ext.bundle"), Binaries.macho(minos: "15.0"))
      File.binwrite(File.join(dir, "Program"), Binaries.macho(minos: "15.0"))
      File.binwrite(File.join(dir, "lib/universal"), "#{[0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 2].pack('C*')}parts")
      File.binwrite(File.join(dir, "lib/Foo.class"), "#{[0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 52].pack('C*')}class")
      File.binwrite(File.join(dir, "lib/ruby/ext.so"), Binaries.pe(needed: %w[x64-ucrt-ruby340.dll libother.dll]))
      File.write(File.join(dir, "main.rb"), "puts 1\n")
      File.symlink("Program", File.join(dir, "link"))

      assert_equal %w[Program lib/ruby/ext.bundle lib/universal], Fledge::Signing.code_files(dir, :macho).map { |path| path.delete_prefix("#{dir}/") }
      assert_equal %w[lib/ruby/ext.so], Fledge::Signing.code_files(dir, :pe).map { |path| path.delete_prefix("#{dir}/") }
    end
  end

  # A gem's build can leave object files beside its extension; they are
  # Mach-O too, but codesign signs only what runs or loads.
  def test_a_mac_signs_no_object_file
    Dir.mktmpdir do |dir|
      object = File.join(dir, "ext.o")
      File.binwrite(object, [0xFEEDFACF, 0x0100000C, 0, 1].pack("V4"))
      bundle = File.join(dir, "ext.bundle")
      File.binwrite(bundle, [0xFEEDFACF, 0x0100000C, 0, 8].pack("V4"))

      assert Fledge::MacSigning.object_file?(object)
      refute Fledge::MacSigning.object_file?(bundle)
    end
  end

  # Notarization asks for the hardened runtime, a secure timestamp, and
  # every Mach-O file signed; YJIT asks for executable memory made
  # without MAP_JIT, and Briefcase lets every app load libraries it did
  # not sign.
  def test_a_mac_signs_code_with_the_hardened_runtime_a_timestamp_and_its_entitlements
    signing = Fledge::MacSigning.new("Example")

    assert_equal ["--force", "--sign", "Example", "--options", "runtime", "--timestamp", "--entitlements", Fledge::MacSigning::ENTITLEMENTS],
      signing.code_options
    entitlements = File.read(Fledge::MacSigning::ENTITLEMENTS)
    assert_equal %w[com.apple.security.cs.allow-unsigned-executable-memory com.apple.security.cs.disable-library-validation],
      entitlements.scan(%r{<key>([^<]+)</key>}).flatten
  end

  # codesign embeds the entitlements file as it is, comment and all, in
  # the signature of every Mach-O file it signs, so the comment says why
  # in its own words and names no decision record, which a later change
  # may delete.
  def test_the_entitlements_every_signature_carries_cite_no_adr
    refute_match(/\bADRs?\b/, File.read(Fledge::MacSigning::ENTITLEMENTS))
  end

  # What a project's entitlements come to, as Fledge::Entitlements::Grant
  # answers it.
  Grant = Struct.new(:code, :program, :programs, :profile)

  # Yields a folder, and the signer that +grant+ goes to, and returns the
  # entitlements that codesign was given for each file, by its path in the
  # folder.
  def entitlements_given(grant)
    Dir.mktmpdir do |dir|
      given = {}
      recording_commands(answer: lambda { |*command|
        next "" if command.include?("--verify")

        list = command.fetch(command.index("--entitlements") + 1)
        command.drop(command.index("--entitlements") + 2).grep(%r{\A/|\A[A-Z]:}).each do |file|
          given[file.delete_prefix("#{dir}/")] = (list == Fledge::MacSigning::ENTITLEMENTS) ? :fledges : Fledge::PropertyList.read(File.binread(list))
        end
      }) { yield dir, Fledge::MacSigning.new("-", grant:) }
      given
    end
  end

  def macho(path)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, Binaries.macho(minos: "15.0"))
    path
  end

  def test_only_the_programs_of_a_console_app_have_its_entitlements
    files = %w[one two bin/ruby bin/one]
    grant = Grant.new({ "code" => true }, { "program" => true }, %w[one two])

    given = entitlements_given(grant) do |dir, signing|
      files.each { |file| macho(File.join(dir, file)) }
      signing.sign_folder(dir)
    end
    assert_equal({ "one" => grant.program, "two" => grant.program, "bin/ruby" => grant.code, "bin/one" => grant.code }, given)
    assert_equal({ "one" => :fledges }, entitlements_given(nil) { |dir, signing| macho(File.join(dir, "one")) && signing.sign_folder(dir) })
  end

  def test_only_the_program_of_a_bundle_has_its_entitlements
    grant = Grant.new({ "code" => true }, { "program" => true }, [])

    given = entitlements_given(grant) do |dir, signing|
      macho(File.join(dir, "A.app/Contents/Resources/lib/a.bundle"))
      signing.sign_bundle(File.join(dir, "A.app"), identifier: "com.example.A", helpers: [macho(File.join(dir, "A.app/Contents/MacOS/cli"))])
    end
    assert_equal({ "A.app/Contents/Resources/lib/a.bundle" => grant.code, "A.app/Contents/MacOS/cli" => grant.code, "A.app" => grant.program }, given)
  end

  # The signature seals what the bundle holds when it is made.
  def test_a_bundle_holds_its_provisioning_profile_before_it_is_signed
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "A.app/Contents/Resources"))
      profile = File.join(dir, "A.app/Contents/embedded.provisionprofile")
      held = nil
      recording_commands(answer: -> (*) { held = File.binread(profile) }) do
        Fledge::MacSigning.new("-", grant: Grant.new({}, {}, [], "a profile")).sign_bundle(File.join(dir, "A.app"), identifier: "com.example.A")
      end
      assert_equal "a profile", held
    end
  end

  # codesign finds the certificate of a part of a name, so it is asked for
  # the team of the one that it signed with, once.
  def test_the_team_is_that_of_the_certificate_codesign_signs_with
    certificate = Fledge::MacSigning::Certificate.new("Developer ID")
    recorded = recording_commands(answer: -> (*command) { command.include?("--display") ? "Authority=A\nTeamIdentifier=ABCDE12345\n" : "" }) do
      assert_equal %w[ABCDE12345 ABCDE12345], [certificate.team, certificate.team]
    end
    assert_equal [%w[codesign --sign], %w[codesign --display]], recorded.runs.map { |command| command.first(2) }

    recording_commands(answer: -> (*) { "TeamIdentifier=not set\n" }) { assert_nil Fledge::MacSigning::Certificate.new("Self-signed").team }
    assert_empty recording_commands { assert_nil Fledge::MacSigning::Certificate.new("-").then { |none| none.team || none.der } }.runs
  end

  def test_no_team_is_in_what_codesign_says_of_an_identity
    refusal = -> (*) { raise Fledge::Error, "codesign failed: Developer ID: ambiguous (matches \"Developer ID Application: Example (ABCDE12345)\")" }
    recording_commands(answer: refusal) do
      error = assert_raises(Fledge::Error) { Fledge::MacSigning::Certificate.new("Developer ID").team }
      assert_equal "codesign failed: Developer ID: ambiguous (matches \"Developer ID Application: Example (...)\")", error.message
    end
  end

  # A project with entitlements keeps its team out of every message, while
  # one with none reads codesign's words whole.
  def test_no_team_is_in_what_codesign_says_as_it_signs_an_app_with_entitlements
    refusal = lambda { |*| raise Fledge::Error, "Developer ID: ambiguous (matches \"Developer ID Application: Example (ABCDE12345)\")" }
    said = [Grant.new({}, {}, []), nil].map do |grant|
      recording_commands(answer: refusal) do
        break assert_raises(Fledge::Error) { Fledge::MacSigning.new("Developer ID", grant:).sign_image("a.dmg") }.message
      end
    end

    assert_equal [
      "Developer ID: ambiguous (matches \"Developer ID Application: Example (...)\")",
      "Developer ID: ambiguous (matches \"Developer ID Application: Example (ABCDE12345)\")",
], said
  end

  # An ad hoc signature has no certificate for a timestamp to stamp.
  def test_the_ad_hoc_identity_takes_no_timestamp
    refute_includes Fledge::MacSigning.new("-").code_options, "--timestamp"
  end

  def test_the_entitlements_are_a_property_list_plutil_accepts
    skip "plutil is macOS's" unless RUBY_PLATFORM.include?("darwin")

    out, status = Open3.capture2e("plutil", "-lint", Fledge::MacSigning::ENTITLEMENTS)
    assert_predicate status, :success?, out
  end

  # signtool signs with SHA-256 and a timestamp from DigiCert's server, as
  # Briefcase's default is, so a signature outlives its certificate.
  def test_windows_signs_with_sha256_and_a_timestamp
    signing = Fledge::WindowsSigning.new(THUMBPRINT, env: {})

    assert_equal ["sign", "/sha1", THUMBPRINT, "/fd", "sha256", "/tr", "http://timestamp.digicert.com", "/td", "sha256"],
      signing.arguments
  end

  # makensis signs the installer it writes, and the uninstaller inside
  # it, with the same command (NSIS 3.08's !finalize and !uninstfinalize).
  def test_the_installer_and_its_uninstaller_are_signed_as_makensis_writes_them
    Dir.mktmpdir do |dir|
      signtool = File.join(dir, "signtool.exe")
      File.write(signtool, "")
      signing = Fledge::WindowsSigning.new(THUMBPRINT, env: { "PATH" => dir })

      assert_equal "\"#{Fledge::Nsis.host_path(signtool)}\" sign /sha1 #{THUMBPRINT} /fd sha256 /tr http://timestamp.digicert.com /td sha256 \"%1\"",
        signing.command_line
    end
  end

  # signtool comes with the Windows SDK, which puts it on no PATH; Fledge
  # takes the newest the SDK installed for this computer's architecture.
  def test_signtool_is_found_on_the_path_and_then_in_the_windows_sdk
    Dir.mktmpdir do |dir|
      kits = File.join(dir, "Windows Kits", "10", "bin")
      %w[10.0.22621.0 10.0.26100.0].each do |version|
        %w[x64 arm64].each do |arch|
          FileUtils.mkdir_p(File.join(kits, version, arch))
          File.write(File.join(kits, version, arch, "signtool.exe"), "")
        end
      end
      env = { "PATH" => File.join(dir, "nothing"), "ProgramFiles(x86)" => dir, "PROCESSOR_ARCHITECTURE" => "AMD64" }

      assert_equal File.join(kits, "10.0.26100.0", "x64", "signtool.exe"), Fledge::WindowsSigning.signtool(env)
      assert_equal File.join(kits, "10.0.26100.0", "arm64", "signtool.exe"),
        Fledge::WindowsSigning.signtool(env.merge("PROCESSOR_ARCHITECTURE" => "ARM64"))

      on_path = File.join(dir, "bin")
      FileUtils.mkdir_p(on_path)
      File.write(File.join(on_path, "signtool.exe"), "")
      assert_equal File.join(on_path, "signtool.exe"), Fledge::WindowsSigning.signtool(env.merge("PATH" => on_path))

      error = assert_raises(Fledge::Error) { Fledge::WindowsSigning.signtool({ "PATH" => "" }) }
      assert_match(/\Afledge build --sign needs signtool, which is on no PATH and in no Windows SDK\. Install the Windows SDK/, error.message)
      assert_includes error.message, "Microsoft.Windows.SDK.BuildTools"
    end
  end
end
