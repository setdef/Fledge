# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/fledge_folder"
require "digest"
require "stringio"

# fledge build's arguments, through real streams, with runtimes from a
# FLEDGE_RUNTIME_DIR of fake runtimes.
class BuildCommandTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    @runtimes = File.join(@dir, "runtimes")
    FileUtils.mkdir_p(@runtimes)
    Fledge::Platform.names.each { |name| FakeRuntime.write(@runtimes, Fledge::Platform.find(name)) }
    @app = FakeApp.write(@dir)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # The absolute path of +path+, as a build run in @dir prints it.
  def absolute(path)
    Dir.chdir(@dir) { File.expand_path(path) }
  end

  # The options of +argv+ after +words+, as the command reads them.
  def options(argv, words = ["build"])
    Fledge::CLI::Build::Options.of(Fledge::CLI::CommandLine.values_of(words, argv))
  end

  def build(*argv, host: Gem::Platform.new("x86_64-linux"), env: { "FLEDGE_RUNTIME_DIR" => @runtimes }, ruby: RUBY_VERSION, sums: nil, fledge: Fledge::Assembly::FledgeTool.new)
    out = StringIO.new
    err = StringIO.new
    sums ||= FakeRuntime.sums(@runtimes)
    env = { "XDG_CACHE_HOME" => File.join(@dir, "cache") }.merge(env)
    status = Dir.chdir(@dir) { Fledge::CLI::Build.new(out:, err:, env:, host:, ruby:, sums:, fledge:).call(argv) }
    [out.string, err.string, status]
  end

  def test_a_license_rubygems_does_not_list_is_warned_of_and_builds
    File.write(File.join(@app, "fledge.kdl"), "license \"Apache2\"\n")

    _, err, status = build("hello")

    assert_equal 0, status, err
    assert_includes err, "fledge build: warning: fledge.kdl's license names Apache2, which isn't on RubyGems' list of SPDX identifiers. Did you mean Apache-2.0?\n"
  end

  # An app runs on the Ruby minor version that runs fledge
  # build, as Briefcase and PyInstaller package the Python that runs
  # them. The fake runtimes are Ruby 4.1.0.
  def test_a_build_on_another_ruby_minor_than_the_runtimes_fails
    out, err, status = build("hello", ruby: "4.2.0")

    assert_equal [1, ""], [status, out]
    assert_equal "fledge build: You are running Ruby 4.2.0, and Fledge #{Fledge::VERSION}'s runtime for x86_64-linux is Ruby 4.1.0.\n" \
      "fledge build: An app runs on the Ruby you build it with: run fledge build with Ruby 4.1, or use a Fledge release that has a runtime for Ruby 4.2.\n",
      err
    refute_path_exists File.join(@dir, "dist/Hello-x86_64-linux")
  end

  # +platform+'s fake opt-in runtime, holding a bill of materials of
  # +licenses+, and +extra+.
  def opt_in_runtime(platform, licenses, extra = [])
    FakeRuntime.write(@runtimes, platform, opt_in: true, extra: [FakeRuntime.sbom(licenses), *extra])
  end

  # ADR 111: the choice is the project's, and every build for a platform
  # that has one takes its opt-in runtime, says what it holds on standard
  # error, and prints what any build does on standard output.
  def test_a_project_that_opts_in_builds_on_the_opt_in_runtime_and_is_told_what_it_holds
    %w[x86_64-linux aarch64-linux].each do |name|
      opt_in_runtime(Fledge::Platform.find(name), "zlib" => "Zlib", "libfuse, which mounts" => "LGPL-2.1-only", "libxcrypt, which backs" => "LGPL-2.1-or-later")
      File.write(File.join(@app, "fledge.kdl"), "accept-additional-license-obligations { opt-in-components }\n")

      out, err, status = build("hello", host: Gem::Platform.new(name))

      assert_equal [0, "#{absolute("dist/Hello-#{name}.tar.gz")}\n"], [status, out]
      assert_equal "fledge.kdl's accept-additional-license-obligations puts this in the app or its installers:\n" \
        "  opt-in-components: #{name}'s opt-in runtime, with libfuse (LGPL-2.1-only) and libxcrypt (LGPL-2.1-or-later), " \
        "whose licenses and sources are in the app's notices folder\n", err
      folder = File.join(@dir, "dist/Hello-#{name}")
      assert_path_exists File.join(folder, "notices/sbom.spdx.json"), "the app holds the opt-in runtime's files"
      assert_includes File.readlines(File.join(folder, "fledge.cfg"), chomp: true), "# Built on its platform's opt-in runtime."
    end
  end

  # On an opt-in runtime whose ruby is Outfit's opt-in ruby, the
  # runtime's bill lists what Fledge adds, such as libfuse, and refers to
  # Outfit's bill for the ruby's, such as libxcrypt: the build names
  # every component the app gets that asks more than a notice.
  def test_a_build_on_an_opt_in_runtime_of_outfits_ruby_names_outfits_components_too
    platform = Fledge::Platform.find("x86_64-linux")
    bills = [FakeRuntime.sbom_beside_outfits("libfuse, which mounts" => "LGPL-2.1-only"), FakeRuntime.outfit_sbom("libxcrypt, which backs" => "LGPL-2.1-or-later")]
    FakeRuntime.write(@runtimes, platform, opt_in: true, extra: bills)
    File.write(File.join(@app, "fledge.kdl"), "accept-additional-license-obligations { opt-in-components }\n")

    out, err, status = build("hello")

    assert_equal [0, "#{absolute('dist/Hello-x86_64-linux.tar.gz')}\n"], [status, out]
    assert_equal "fledge.kdl's accept-additional-license-obligations puts this in the app or its installers:\n" \
      "  opt-in-components: x86_64-linux's opt-in runtime, with libfuse (LGPL-2.1-only) and libxcrypt (LGPL-2.1-or-later), " \
      "whose licenses and sources are in the app's notices folder\n", err
    assert_path_exists File.join(@dir, "dist/Hello-x86_64-linux/notices/outfit/sbom.spdx.json")
  end

  def test_a_project_that_does_not_opt_in_builds_on_the_default_runtime_without_a_word
    opt_in_runtime(Fledge::Platform.find("x86_64-linux"), "libxcrypt" => "LGPL-2.1-or-later")
    File.write(File.join(@app, "fledge.kdl"), "linux {\n    system-libraries \"libgtk-3.so.0\"\n}\n")

    out, err, status = build("hello")

    assert_equal [0, "", "#{absolute('dist/Hello-x86_64-linux.tar.gz')}\n"], [status, err, out]
    refute_includes File.read(File.join(@dir, "dist/Hello-x86_64-linux/notices/sbom.spdx.json")), "libxcrypt"
  end

  # A release may lack a platform's opt-in runtime, and a build never falls
  # back to the default one for a platform that has one.
  def test_a_platform_the_release_has_no_opt_in_runtime_for_fails_and_writes_nothing
    File.write(File.join(@app, "fledge.kdl"), "accept-additional-license-obligations { opt-in-components }\n")

    out, err, status = build("hello", host: Gem::Platform.new("x64-mingw-ucrt"), env: { "XDG_CACHE_HOME" => File.join(@dir, "cache") })

    file = Fledge::Runtimes.kit_name(Fledge::Platform.find("x64-mingw-ucrt"), opt_in: true)
    message = "fledge build: The v#{Fledge::VERSION} release's SHA256SUMS lists no #{file}, so Fledge #{Fledge::VERSION} has no opt-in runtime for x64-mingw-ucrt " \
      "to download, and builds on no other runtime in its place. To build on its default runtime, take accept-additional-license-obligations out of fledge.kdl.\n"
    assert_equal [1, "", message], [status, out, err]
    refute_path_exists File.join(@dir, "dist")
  end

  # ADR 111: a platform whose opt-in runtime holds no component under a
  # license Outfit rules "opt-in only" says so plainly.
  def test_an_opt_in_runtime_with_no_opt_in_only_component_says_so_plainly
    opt_in_runtime(Fledge::Platform.find("arm64-darwin"), "zlib" => "Zlib")
    File.write(File.join(@app, "fledge.kdl"), "accept-additional-license-obligations { opt-in-components }\n")

    out, err, status = build("hello", host: Gem::Platform.new("arm64-darwin-25"))

    assert_equal [0, "#{absolute('dist/Hello-arm64-darwin.tar.gz')}\n"], [status, out]
    assert_equal "fledge.kdl's accept-additional-license-obligations puts this in the app or its installers:\n  opt-in-components: arm64-darwin's opt-in runtime, which holds no component under a license Outfit rules \"opt-in only\"\n", err
    assert_includes File.readlines(File.join(@dir, "dist/Hello-arm64-darwin/fledge.cfg"), chomp: true), Fledge::Assembly::OPT_IN
  end

  # The runtime carries the newest patch of its Ruby minor, which is
  # Fledge's to move.
  def test_a_build_on_another_patch_of_the_runtimes_ruby_builds
    out, err, status = build("hello", ruby: "4.1.1")

    assert_equal [0, "", "#{absolute('dist/Hello-x86_64-linux.tar.gz')}\n"], [status, err, out]
  end

  def test_the_build_is_for_this_computer_and_the_default_out_is_dist
    out, err, status = build("hello", host: Gem::Platform.new("arm64-darwin-25"))

    assert_equal [0, ""], [status, err]
    assert_equal "#{absolute('dist/Hello-arm64-darwin.tar.gz')}\n", out
    assert_path_exists File.join(@dir, "dist/Hello-arm64-darwin/Hello")
  end

  # Beside each file it prints, the build writes that file's SHA-256 in
  # sha256sum's format, which a package manager's recipe needs, and does
  # not print it.
  def test_the_archive_gets_a_checksum_file_beside_it_that_is_not_printed
    out, err, status = build("hello")

    archive = File.join(@dir, "dist/Hello-x86_64-linux.tar.gz")
    assert_equal [0, "", "#{absolute('dist/Hello-x86_64-linux.tar.gz')}\n"], [status, err, out]
    assert_equal "#{Digest::SHA256.file(archive).hexdigest}  Hello-x86_64-linux.tar.gz\n",
      File.binread("#{archive}.sha256")
  end

  def test_the_checksum_file_checks_with_sha256sum
    tool = %w[sha256sum shasum].find { |name| system(name, "--version", out: File::NULL, err: File::NULL) }
    skip "neither sha256sum nor shasum is on this computer" unless tool

    build("hello")

    arguments = (tool == "shasum") ? ["shasum", "-a", "256", "-c"] : ["sha256sum", "-c"]
    assert system(*arguments, "Hello-x86_64-linux.tar.gz.sha256", chdir: File.join(@dir, "dist"), out: File::NULL)
  end

  def test_on_another_computer_the_build_is_for_that_computer
    out, err, status = build("hello", host: Gem::Platform.new("aarch64-linux"))

    assert_equal [0, "", "#{absolute('dist/Hello-aarch64-linux.tar.gz')}\n"], [status, err, out]
  end

  def test_out_and_path_take_their_equals_and_double_dash_forms
    out, _, status = build("--out=elsewhere", "--", "hello")

    assert_equal 0, status
    assert_equal "#{absolute('elsewhere/Hello-x86_64-linux.tar.gz')}\n", out
  end

  # A person may use the paths from another folder than the build ran
  # in, as a script that changes folders first does, whatever form --out
  # was written in.
  def test_the_paths_are_absolute_whatever_form_out_was_written_in
    given = ["./dist/../here/there", File.join(@dir, "absolute"), "../#{File.basename(@dir)}/dotted"]
    given.each do |folder|
      out, _, status = build("-o", folder, "hello")

      assert_equal 0, status
      assert_equal "#{absolute(folder)}/Hello-x86_64-linux.tar.gz\n", out
      assert_path_exists File.join(absolute(folder), "Hello-x86_64-linux.tar.gz")
    end
  end

  # A separate value that starts with a dash is the next flag with its
  # value missing, so a value that starts with one is written after =.
  def test_a_value_that_starts_with_a_dash_is_written_after_the_equals
    options = options(%w[--out=./-x --sign=-me --notarize=-p --from=-app hello])

    assert_equal ["./-x", "-me", "-p", "-app", "hello"], [options.out, options.sign, options.notarize, options.from, options.path]
    assert_equal "-c", options(%w[--sign-command=-c]).sign_command
  end

  # --sign names the identity a desktop build signs with.
  def test_sign_takes_an_identity_in_either_form
    assert_equal "Developer ID Application: Example", options(["--sign", "Developer ID Application: Example", "hello"]).sign
    assert_equal "-", options(%w[--sign=- hello]).sign
    assert_nil options(%w[hello]).sign
  end

  # Linux apps carry no signature for their system to check.
  def test_a_linux_build_with_an_identity_fails
    out, err, status = build("--sign", "me", "hello")

    assert_equal [1, ""], [status, out]
    assert_includes err, "fledge build: --sign signs apps for macOS and Windows"
  end

  # --sign-command names the developer's own signing command,
  # and --notarize the keychain profile notarytool reads; neither is in
  # fledge.kdl, which other people build too.
  def test_sign_command_and_notarize_take_their_values_in_either_form
    options = options(["--sign-command", "signtool sign /a %1", "hello"])
    assert_equal ["signtool sign /a %1", nil], [options.sign_command, options.notarize]
    options = options(["--sign=Developer ID Application: Example", "--notarize=fledge", "hello"])
    assert_equal ["Developer ID Application: Example", "fledge"], [options.sign, options.notarize]
    assert_equal "a=b %1", options(["--sign-command=a=b %1"]).sign_command
  end

  # ADR 111: a Windows app on a default runtime leaves NSIS out of the
  # tools build-tools puts in it, and the build says which line would put
  # it there; an app on the opt-in runtime says nothing.
  def test_build_tools_says_it_leaves_nsis_out_of_a_default_windows_app
    windows = Fledge::Platform.find("x64-mingw-ucrt")
    FakeRuntime.write(@runtimes, windows, extra: [Fledge::Entry.file("tools/nsis/Bin/makensis.exe", "MZ")])
    File.write(File.join(@app, "fledge.kdl"), "build-tools #true\n")

    _, err, = build("hello", host: Gem::Platform.new("x64-mingw-ucrt"), fledge: Fledge::Assembly::FledgeTool.new(FledgeFolder.write(@dir)))

    assert_includes err, "build-tools leaves NSIS out of the app's tools folder, since its makensis holds LZMA's compressor, which is under the CPL-1.0 and which only an app on " \
      "the opt-in runtime may contain. Without NSIS, fledge build --from this app writes no setup program. " \
      "To have NSIS in the app, write accept-additional-license-obligations { opt-in-components } in fledge.kdl.\n"
  end

  # A command that signs runs only for Windows, and notarization is
  # Apple's, for macOS; Apple notarizes no ad hoc signature.
  def test_signing_a_build_for_the_wrong_system_fails
    windows = Gem::Platform.new("x64-mingw-ucrt")
    mac = Gem::Platform.new("arm64-darwin-25")
    {
      [%w[--sign-command sign.cmd hello], Gem::Platform.new("x86_64-linux")] => "fledge build: --sign-command signs Windows apps; " \
        "on macOS sign with --sign IDENTITY, and a Linux app carries no signature for its system to check\n",
      [%w[--sign-command sign.cmd hello], mac] => "fledge build: --sign-command signs Windows apps; " \
        "on macOS sign with --sign IDENTITY, and a Linux app carries no signature for its system to check\n",
      [%w[--sign 0123456789ABCDEF0123456789ABCDEF01234567 --notarize me hello], windows] =>
        "fledge build: --notarize has Apple notarize a macOS app; build it on a Mac, or build this one without --notarize\n",
      [%w[--sign - --notarize me hello], mac] => "fledge build: --notarize needs a Developer ID Application identity in --sign; " \
        "Apple does not notarize an ad hoc signature (-)\n",
    }.each do |(argv, host), message|
      out, err, status = build(*argv, host:)

      assert_equal [1, "", message], [status, out, err], argv.inspect
    end
  end

  # A contributor with no identity builds the project as it is, on any
  # system, and is told what the app goes without.
  def test_an_unsigned_mac_app_has_none_of_the_projects_entitlements_and_the_build_says_so
    File.write(File.join(@app, "fledge.kdl"), "macos { entitlements \"app.entitlements\" }\n")
    File.write(File.join(@app, "app.entitlements"), Fledge::PropertyList.dump({ "com.apple.developer.healthkit" => true }))
    said = "fledge build: No identity signs the app, so it has none of the entitlements in app.entitlements: com.apple.developer.healthkit. " \
      "To have them, sign it on a Mac, with --sign IDENTITY.\n"

    [[%w[hello], "arm64-darwin-25"], [%w[--target arm64-darwin hello], "x86_64-linux"], [%w[--target arm64-darwin hello], "x64-mingw-ucrt"]].each do |argv, host|
      _, err, status = build(*argv, host: Gem::Platform.new(host))

      assert_equal 0, status, err
      assert_includes err, said, host
    end
    assert_empty build("hello")[1], "a Linux app has no use for the file"
  end

  def test_a_signed_mac_app_is_refused_what_macos_would_not_open_before_a_runtime_is_looked_for
    File.write(File.join(@app, "fledge.kdl"), "macos { entitlements \"app.entitlements\" }\n")
    [[Fledge::PropertyList.dump({ "com.apple.developer.healthkit" => true }), "com.apple.developer.healthkit"], ["", "can't read app.entitlements"]].each do |file, message|
      File.write(File.join(@app, "app.entitlements"), file)

      _, err, status = build("--sign", "-", "hello", host: Gem::Platform.new("arm64-darwin-25"), env: { "FLEDGE_RUNTIME_DIR" => File.join(@dir, "none") })

      assert_equal 1, status
      assert_includes err, message
      refute_includes err, "FLEDGE_RUNTIME_DIR"
    end
  end

  # The file is read for a Mac app alone, and before anything is downloaded.
  def test_a_mac_apps_info_plist_is_read_before_a_runtime_is_looked_for_and_by_no_other_build
    File.write(File.join(@app, "fledge.kdl"), "kind \"windowed\"\nidentifier \"com.example.Hello\"\nmacos { info-plist \"Info.plist\" }\n")
    File.write(File.join(@app, "Info.plist"), Fledge::PropertyList.dump({ "CFBundleName" => "x" }))

    _, err, status = build("hello", host: Gem::Platform.new("arm64-darwin-25"), env: { "FLEDGE_RUNTIME_DIR" => File.join(@dir, "none") })

    assert_equal 1, status
    assert_includes err, "Info.plist has CFBundleName"
    refute_includes err, "FLEDGE_RUNTIME_DIR"
    FileUtils.rm(File.join(@app, "Info.plist"))
    assert_equal 0, build("hello").last, "a Linux app has no use for the file"
  end

  # A profile is Apple's, for a Mac app that a Mac signs, and a build of any
  # other app refuses the flag before it reads the file, which isn't there.
  def test_a_provisioning_profile_is_refused_where_no_mac_app_is_signed
    refusal = "fledge build: --provisioning-profile gives a profile of Apple's to a macOS app; build it on a Mac, or build this one without --provisioning-profile\n"
    flag = %w[--sign me --provisioning-profile none]

    [
      [[*flag, "hello"], "x86_64-linux"],
      [[*flag, "hello"], "x64-mingw-ucrt"],
      [[*flag, "--target", "arm64-darwin", "hello"], "x86_64-linux"],
      [[*flag, "--target", "x64-mingw-ucrt", "hello"], "arm64-darwin-25"],
].each do |argv, host|
      out, err, status = build(*argv, host: Gem::Platform.new(host))

      assert_equal [1, ""], [status, out], host
      assert_includes err, refusal, host
      refute_includes err, "there is none at the path"
    end
  end

  def test_a_profile_that_is_no_file_stops_a_mac_app_before_a_runtime_is_looked_for
    _, err, status = build("--sign", "-", "--provisioning-profile", "none", "hello", host: Gem::Platform.new("arm64-darwin-25"), env: { "FLEDGE_RUNTIME_DIR" => File.join(@dir, "none") })

    assert_equal [1, "fledge build: --provisioning-profile takes the path of a file, and there is none at the path you gave.\n"], [status, err]
  end

  # FLEDGE_SIGN_COMMAND is a Windows build's default for --sign-command:
  # a build for any other system, which it could not sign, ignores it.
  def test_the_signing_command_in_the_environment_is_only_windows
    out, err, status = build("hello", env: { "FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_SIGN_COMMAND" => "false %1" })

    assert_equal [0, "#{absolute('dist/Hello-x86_64-linux.tar.gz')}\n", ""], [status, out, err]
  end

  def test_the_path_defaults_to_the_current_directory
    out = StringIO.new
    status = Dir.chdir(@app) do
      Fledge::CLI::Build.new(out:, err: StringIO.new, env: { "FLEDGE_RUNTIME_DIR" => @runtimes, "XDG_CACHE_HOME" => File.join(@dir, "cache") },
        host: Gem::Platform.new("x86_64-linux"), sums: FakeRuntime.sums(@runtimes)).call(["-o", "../dist"])
    end

    assert_equal 0, status
    assert_equal "#{Dir.chdir(@app) { File.expand_path('../dist/Hello-x86_64-linux.tar.gz') }}\n", out.string
  end

  # fledge build reads every operand as a path: a phone's project is
  # fledge ios project's to write.
  def test_a_phones_name_is_a_path
    assert_equal "ios", options(%w[ios]).path
    assert_equal "android", options(%w[-o out android]).path
    error = assert_raises(Fledge::UsageError) { options(%w[ios hello]) }
    assert_equal "takes one PATH, but got 'ios' and 'hello'", error.message
  end

  # A phone's name with no such folder is the phone's project asked for
  # as fledge build ios asked for it, so the error names the command
  # that writes it.
  def test_a_phones_name_with_no_such_folder_names_the_phones_command
    error = assert_raises(Fledge::UsageError) { build("android") }
    assert_equal "builds the app for this computer, and finds no android here to build. " \
      "Write the phone's project with fledge android project.", error.message
  end

  # A folder of that name is a project like any other.
  def test_a_folder_named_for_a_phone_is_built
    FileUtils.mkdir_p(File.join(@dir, "ios"))
    _, err, status = build("ios")

    assert_equal 1, status
    assert_match(/\Afledge build: ios is a folder with no main\.rb/, err)
  end

  # A phone's project takes none of the options that sign or build from
  # a desktop app.
  def test_a_phones_project_refuses_the_desktops_options
    {
      %w[--sign me] => "--sign signs desktop apps; sign a phone's app with Xcode or Gradle",
      %w[--sign-command sign.cmd] => "--sign-command signs desktop apps; sign a phone's app with Xcode or Gradle",
    }.each do |argv, message|
      error = assert_raises(Fledge::UsageError, argv.inspect) { options(argv, ["ios", "project"]) }
      assert_equal message, error.message
    end
  end

  # Usage errors are the command line's to report, with the usage and
  # exit status 2 (Fledge::CLI), so the command raises them.
  def test_usage_mistakes_raise_a_usage_error
    {
      %w[-t x86_64-linux hello] => "-t is gone: write --target PLATFORM.",
      %w[--target=windows hello] => "'windows' is not a platform Fledge has runtimes for. Did you mean x64-mingw-ucrt? " \
        "Platforms: #{Fledge::Platform.names.join(', ')}.",
      %w[--target] => "--target needs a PLATFORM",
      %w[--out] => "--out needs a DIR",
      %w[--out=] => "--out needs a DIR",
      %w[--out --sign x] => "--out needs a DIR, but the next word, '--sign', starts with a dash; write a value that starts with a dash as --out=VALUE",
      %w[-o --] => "-o needs a DIR, but the next word, '--', starts with a dash; write a value that starts with a dash as --out=VALUE",
      %w[--sign -x] => "--sign needs an IDENTITY, but the next word, '-x', starts with a dash; write a value that starts with a dash as --sign=VALUE",
      %w[--sign-command --out] => "--sign-command needs a COMMAND, but the next word, '--out', starts with a dash; write a value that starts with a dash as --sign-command=VALUE",
      %w[--sign me --notarize --from] => "--notarize needs a PROFILE, but the next word, '--from', starts with a dash; write a value that starts with a dash as --notarize=VALUE",
      %w[--from -o] => "--from needs an APP, but the next word, '-o', starts with a dash; write a value that starts with a dash as --from=VALUE",
      %w[--frobnicate hello] => "unrecognized option '--frobnicate'",
      %w[hello other] => "takes one PATH, but got 'hello' and 'other'",
      %w[--sign] => "--sign needs an IDENTITY",
      %w[--sign=] => "--sign needs an IDENTITY",
      %w[--sign-command] => "--sign-command needs a COMMAND",
      %w[--sign-command=] => "--sign-command needs a COMMAND",
      %w[--provisioning-profile] => "--provisioning-profile needs a FILE",
      %w[--provisioning-profile a hello] => "--provisioning-profile needs --sign IDENTITY, since macOS reads a profile only for a signed app",
      %w[--notarize] => "--notarize needs a PROFILE",
      ["--notarize", "", "hello"] => "--notarize needs a PROFILE",
      %w[--notarize=] => "--notarize needs a PROFILE",
      %w[--sign me --sign-command sign.cmd hello] => "--sign and --sign-command each sign the app; give one of them",
      %w[--notarize me hello] => "--notarize needs --sign IDENTITY, the Developer ID Application identity Apple notarizes",
      %w[--sign-command sign.cmd --notarize me hello] => "--notarize needs --sign IDENTITY, the Developer ID Application identity Apple notarizes",
    }.each do |argv, message|
      error = assert_raises(Fledge::UsageError, argv.inspect) { build(*argv) }
      assert_equal message, error.message, argv.inspect
    end
  end

  def test_build_failures_print_one_line_and_exit_one
    {
      %w[nowhere] => "fledge build: nowhere does not exist. Build the program you run, such as exe/my_app or main.rb.\n",
      %w[-o hello hello] => "fledge build: --out can't be the app's own folder, hello\n",
    }.each do |argv, message|
      out, err, status = build(*argv)

      assert_equal [1, "", message], [status, out, err], argv.inspect
    end
  end

  def test_a_computer_with_no_runtime_cannot_build
    _, err, status = build("hello", host: Gem::Platform.new("x86_64-darwin-23"))

    assert_equal 1, status
    assert_equal "fledge build: Fledge has no runtime for this computer's platform (x86_64-darwin-23). " \
      "Build on one it has: arm64-darwin, x86_64-linux, aarch64-linux, x86_64-linux-musl, aarch64-linux-musl, x64-mingw-ucrt, aarch64-mingw-ucrt.\n", err
  end

  def test_a_missing_runtime_is_an_error
    FileUtils.rm_f(Dir.glob(File.join(@runtimes, "fledge-{runtime,kit}-*-aarch64-linux.tar.gz")))

    _, err, status = build("hello", host: Gem::Platform.new("aarch64-linux"))

    assert_equal 1, status
    assert_equal "fledge build: FLEDGE_RUNTIME_DIR is #{@runtimes}, which has no " \
      "fledge-kit-#{Fledge::VERSION}-aarch64-linux.tar.gz\n", err
  end

  # A copy of a release in FLEDGE_RUNTIME_DIR that is not the release's
  # stops the build before anything is written; one you say you built
  # yourself builds, and standard error says it was not checked.
  def test_a_runtime_in_the_folder_that_does_not_match_the_release_fails_unless_you_say_you_built_it
    sums = FakeRuntime.sums(@runtimes)
    kit = File.join(@runtimes, Fledge::Runtimes.kit_name(Fledge::Platform.find("x86_64-linux")))
    pinned = Digest::SHA256.file(kit).hexdigest
    File.binwrite(kit, File.binread(kit)[0, 200])

    out, err, status = build("hello", sums:)

    assert_equal [1, ""], [status, out]
    assert_equal "fledge build: FLEDGE_RUNTIME_DIR is #{@runtimes}, whose #{File.basename(kit)} has SHA-256 " \
      "#{Digest::SHA256.file(kit).hexdigest}, but the v#{Fledge::VERSION} release's SHA256SUMS lists #{pinned} for it. " \
      "Copy it again " \
      "from the v#{Fledge::VERSION} release, or, if you built it yourself (rake runtime), set " \
      "FLEDGE_RUNTIME_DIR_UNCHECKED=1 to use it unchecked.\n", err
    refute_path_exists File.join(@dir, "dist")

    FakeRuntime.write(@runtimes, Fledge::Platform.find("x86_64-linux"), extra: [Fledge::Entry.file("built-here", "")])
    out, err, status = build("hello", env: { "FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1" }, sums:)

    assert_equal [0, "#{absolute('dist/Hello-x86_64-linux.tar.gz')}\n"], [status, out]
    assert_equal "#{File.basename(kit)} in FLEDGE_RUNTIME_DIR (#{@runtimes}) is used unchecked, " \
      "since FLEDGE_RUNTIME_DIR_UNCHECKED is set\n", err
  end

  # A windowed app's installer is printed after its archive.
  def test_a_windowed_apps_installer_follows_its_archive
    skip "an AppImage is built on Linux, with mksquashfs" unless RUBY_PLATFORM.include?("linux") && system("mksquashfs", "-version", out: File::NULL)
    linux = Fledge::Platform.find("x86_64-linux")
    opt_in_runtime(linux, { "libfuse, which mounts" => "LGPL-2.1-only" }, [Fledge::Entry.file("tools/appimage-runtime", "\x7FELF", mode: 0o755)])
    File.write(File.join(@app, "fledge.kdl"),
      "name \"Hello Window\"\nkind windowed\nidentifier \"com.example.HelloWindow\"\naccept-additional-license-obligations { opt-in-components }\n")

    out, err, status = build("hello")

    assert_equal [0, "fledge.kdl's accept-additional-license-obligations puts this in the app or its installers:\n  opt-in-components: x86_64-linux's opt-in runtime, with libfuse (LGPL-2.1-only), whose licenses and sources are in the app's notices folder\n"],
      [status, err]
    assert_equal "#{absolute('dist/Hello Window-x86_64-linux.tar.gz')}\n#{absolute('dist/Hello Window-x86_64-linux.AppImage')}\n", out
    image = File.join(@dir, "dist/Hello Window-x86_64-linux.AppImage")
    assert_equal "#{Digest::SHA256.file(image).hexdigest}  Hello Window-x86_64-linux.AppImage\n", File.binread("#{image}.sha256")
  end

  # An AppImage begins with AppImage's runtime, which only an opt-in runtime
  # holds, so a Linux build that lists it without opting in fails before it
  # looks for a runtime or writes anything, and says which line opts in.
  def test_a_linux_build_that_lists_appimage_without_opting_in_fails_and_writes_nothing
    File.write(File.join(@app, "fledge.kdl"), "name \"Hello Window\"\nkind windowed\nidentifier \"com.example.HelloWindow\"\ninstallers appimage\n")

    out, err, status = build("hello", env: { "FLEDGE_RUNTIME_DIR" => File.join(@dir, "no-runtimes") })

    assert_equal [1, ""], [status, out]
    assert_equal [
      "fledge build: #{File.join(File.realpath(@app), 'fledge.kdl')}: installers has appimage, which only a build on the opt-in runtime writes, " \
        "since AppImage's runtime links libfuse, which is under the LGPL-2.1.",
      "fledge build: To build on the opt-in runtime, write accept-additional-license-obligations { opt-in-components } at the top level of fledge.kdl. " \
        "Otherwise, take appimage out of installers.",
], err.lines(chomp: true)
    refute_path_exists File.join(@dir, "dist")
  end

  def test_the_callers_arguments_are_left_unchanged
    argv = %w[-o dist hello].freeze

    Dir.chdir(@dir) do
      Fledge::CLI::Build.new(out: StringIO.new, err: StringIO.new, env: { "FLEDGE_RUNTIME_DIR" => @runtimes, "XDG_CACHE_HOME" => File.join(@dir, "cache") },
        sums: FakeRuntime.sums(@runtimes)).call(argv)
    end

    assert_equal %w[-o dist hello], argv
  end
end
