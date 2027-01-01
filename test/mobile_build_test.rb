# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/gems"
require_relative "support/binaries"
require_relative "support/copies_asked"
require_relative "support/fake_extensions"
require_relative "support/hidden_program"
require_relative "support/mobile_build"
require "stringio"
require "yaml"

# fledge ios project and fledge android project, through real
# streams, with fake mobile runtimes shaped as
# a phone's runtime holds them, real .gem files served at the lockfile's remote,
# and, for iOS, the real XcodeGen where this computer has it.
class MobileBuildTest < Minitest::Test
  include CopiesAsked
  include MobileBuild

  # The lines of fledge.links that link the fake Android runtime's one
  # gem's command, bin/rake, to the ruby program for each ABI.
  RAKE_LINKS = "arm64-v8a\tlibfledgerubyexe.so\tbin/rake\nx86_64\tlibfledgerubyexe.so\tbin/rake\n"

  # A phone's Ruby is the minor version that runs fledge too;
  # the fake runtimes are Ruby 4.1.0.
  def test_a_phone_project_on_another_ruby_minor_than_the_runtimes_fails
    script_app("identifier \"com.example.Hello\"\n")
    out, err, status = build("android", "hello", ruby: "4.2.0")

    assert_equal [1, ""], [status, out]
    assert_includes err, "fledge android project: You are running Ruby 4.2.0, and Fledge #{Fledge::VERSION}'s runtime for android is Ruby 4.1.0.\n"
    refute_path_exists File.join(@dir, "dist/Hello-android")
  end

  # ADR 111: a project that opts in builds a phone's project on the phone's
  # opt-in runtime, and the build says what it holds.
  def test_a_phone_project_that_opts_in_is_built_on_the_phones_opt_in_runtime_and_says_so
    FakeRuntime.write_mobile(@runtimes, Fledge::MobilePlatform.find("android"), opt_in: true, extra: [FakeRuntime.sbom("zlib" => "Zlib", "libfoo, which does" => "MPL-2.0")])
    script_app("accept-additional-license-obligations { opt-in-components }\nidentifier \"com.example.Hello\"\n")

    out, err, status = build("android", "hello")

    assert_equal [0, "#{absolute('dist/Hello-android')}\n"], [status, out]
    assert_equal "fledge.kdl's accept-additional-license-obligations puts this in the app or its installers:\n  opt-in-components: android's opt-in runtime, with libfoo (MPL-2.0), " \
      "whose licenses and sources are in the app's notices folder\n", err
  end

  # A phone's app makes no other app, whatever build-tools says of the
  # project's apps for desktops.
  def test_a_phones_project_has_no_gem_file_of_a_gem_that_it_has_unpacked
    %w[ios android].each do |name|
      under = (name == "ios") ? %w[ios-arm64 ios-arm64-simulator].map { |slice| "OutfittedRuby.xcframework/#{slice}/" } : [""]
      files = %w[gems/rdoc-7.0.4/lib/rdoc.rb cache/rdoc-7.0.4.gem cache/odd-1.0.gem]
      extra = [*under.product(files).map { |folder, path| "#{folder}lib/ruby/gems/4.1.0+5/#{path}" }, "notices/outfit/sources/ruby/gems/rdoc-7.0.4.gem"]
        .map { |path| Fledge::Entry.file(path, "x") }
      FakeRuntime.write_mobile(@runtimes, Fledge::MobilePlatform.find(name), extra:)
      plain = FakeGem.build(@gems, "plain")
      root = gem_project(dependencies: { "plain" => ">= 0" }, locked: [plain], platforms: ["ruby"])
      File.write(File.join(root, "fledge.kdl"), "build-tools #true\n", mode: "a")

      _, err, status = build(name, root)

      assert_equal 0, status, err
      held = Dir.glob("**/lib/ruby/gems/**/*", base: File.join(@dir, "dist/MyApp-#{name}"))
      assert_equal under.size, held.grep(/rdoc\.rb\z/).size
      assert_includes held, "fledge/lib/ruby/gems/4.1.0+5/gems/plain-1.0.0/lib/plain.rb"
      assert_equal ["odd-1.0.gem"], held.grep(/\.gem\z/).map { |path| File.basename(path) }.uniq
      assert_path_exists File.join(@dir, "dist/MyApp-#{name}/fledge/notices/outfit/sources/ruby/gems/rdoc-7.0.4.gem"), "notices stays whole"
    end
  end

  def test_an_android_project_holds_the_runtime_the_app_and_its_identity
    root = script_app(<<~KDL, icons: Fledge::Icon::ANDROID.values)
      name "Bob's & Co"
      identifier "com.example.BobsApp"
      version "2.3.4"
      icon "icons/app"
    KDL

    (out, err, status), asked = copies_asked { build("android", root) }

    printed = absolute("dist/Bob's & Co-android")
    assert_equal [0, "#{printed}\n", ""], [status, out, err]
    project = File.join(@dir, "dist", "Bob's & Co-android")
    assert_equal "# Written by fledge android project: what this app's program runs.\nentry = main.rb\nidentifier = com.example.BobsApp\n",
      File.read(File.join(project, "fledge/fledge.cfg"))
    assert_equal "puts 'hi'\n", File.read(File.join(project, "fledge/app/main.rb"))
    assert_equal "# stdlib\n", File.read(File.join(project, "fledge/lib/ruby/stdlib.rb")), "the runtime's Ruby is the asset's"
    assert_equal "certificates\n", File.read(File.join(project, "fledge/libexec/cert.pem"))
    assert_equal "/* ruby.h */\n", File.read(File.join(project, "fledge/include/ruby-4.1.0+5/ruby.h")), "mkmf finds Ruby's headers"
    refute_path_exists File.join(project, "fledge/include/fledge_ruby.h"), "the app's Ruby has Ruby's headers, not the embedding API's"
    assert_equal "Fledge's runtime for android\n", File.read(File.join(project, "fledge/notices/NOTICES.txt")), "the app carries the notices"
    assert_equal "PK aar", File.read(File.join(project, "libs/FledgeRuby.aar"))
    assert_includes asked.map { |source, _, options| [source, options] }, [File.join(Fledge::MobileProject::TEMPLATES, "android"), { preserve: true }], "the template's modes carry over"
    assert_path_exists File.join(project, "gradlew.bat")

    assert_match(/^apply from: 'fledge.gradle'$/, File.read(File.join(project, "build.gradle")))
    gradle = File.read(File.join(project, "fledge.gradle"))
    assert_includes gradle, "applicationId = 'com.example.BobsApp'"
    assert_includes gradle, "versionCode = 2003004"
    assert_includes gradle, "versionName = '2.3.4'"
    settings = File.read(File.join(project, "settings.gradle"))
    assert_includes settings, "rootProject.name = 'Bob\\'s & Co'"
    assert_includes settings, "id 'com.android.application' version '#{Fledge::MobileProject::Android::AGP}'"
    assert_includes File.read(File.join(project, "src/main/res/values/strings.xml")), "<string name=\"app_name\">Bob\\'s &amp; Co</string>"
    assert_includes File.read(File.join(project, "src/main/AndroidManifest.xml")),
      '<application android:label="@string/app_name" android:icon="@mipmap/ic_launcher">'
    Fledge::Icon::ANDROID.each do |density, size|
      assert_equal "PNG #{size}", File.read(File.join(project, "src/main/res/mipmap-#{density}/ic_launcher.png"))
    end
    leftover = Dir.glob("**/*", File::FNM_DOTMATCH, base: project).select { |path| File.file?(File.join(project, path)) }
      .grep_v(/\.(?:jar|aar|pem)\z/).select { |path| File.read(File.join(project, path)).match?(Fledge::MobileProject::TOKEN) }
    assert_empty leftover, "every mark in the template is filled"
  end

  # Android lets an app run only its native libraries, so a gem's
  # command, bin/NAME, is a link to the runtime's ruby program, which
  # fledge.links makes as the app starts, and RubyGems' wrapper is kept
  # in libexec/commands, where the app's Ruby reads it in that link's
  # place.
  def test_an_android_apps_gem_commands_are_links_to_its_ruby_program
    root = script_app("identifier \"com.example.hello\"\n")

    assert_equal 0, build("android", root)[2]
    project = File.join(@dir, "dist/Hello-android")
    assert_equal "#!/bin/sh\n# rake's wrapper\n", File.read(File.join(project, "fledge/libexec/commands/rake"))
    assert_equal FakeRuntime::ANDROID_LINKS + RAKE_LINKS, File.read(File.join(project, "fledge/fledge.links"))
    refute_path_exists File.join(project, "fledge/bin")
  end

  # A locked gem's command gets RubyGems' wrapper for it, written as the
  # phone's RubyGems writes one (Fledge::GemWrapper), with no desktop
  # runtime to run: FLEDGE_RUNTIME_DIR here holds only the phones', as
  # on the computers CI writes an Android project on.
  def test_an_android_apps_locked_gems_commands_need_no_desktop_runtime
    tool = FakeGem.build(@gems, "tool", "1.0.0", executables: %w[tool],
      files: { "lib/tool.rb" => "# tool\n", "exe/tool" => "#!/usr/bin/env ruby -w\nputs 'tool'\n" })
    root = gem_project(dependencies: { "tool" => ">= 0" }, locked: [tool], platforms: %w[ruby arm64-darwin x86_64-linux])
    assert_equal %w[android ios].map { |name| FakeRuntime.archive_name(Fledge::MobilePlatform.find(name)) }.sort,
      Dir.children(@runtimes).grep(/\Afledge-runtime-/).sort, "only the phones' runtimes are at hand"

    out, err, status = build("android", root)

    assert_equal [0, "#{absolute('dist/MyApp-android')}\n"], [status, out], err
    root = File.join(@dir, "dist/MyApp-android/fledge")
    wrapper = File.read(File.join(root, "libexec/commands/tool"))
    assert wrapper.start_with?("#!/bin/sh\n# -*- ruby -*-\n"), wrapper
    assert_includes wrapper, "\n#!/usr/bin/env ruby -w\n"
    assert_includes wrapper, "Gem.activate_and_load_bin_path('tool', 'tool', version)"
    assert_includes File.read(File.join(root, "fledge.links")), "x86_64\tlibfledgerubyexe.so\tbin/tool\n"
  end

  def test_an_app_without_an_icon_gets_the_systems_own
    root = script_app("identifier \"com.example.Hello\"\n")

    _, err, status = build("android", root)

    assert_equal 0, status, err
    assert_includes read("dist/Hello-android/src/main/AndroidManifest.xml"), "<application android:label=\"@string/app_name\">"
    assert_empty Dir.glob(File.join(@dir, "dist/Hello-android/src/main/res/mipmap-*"))
    assert_includes read("dist/Hello-android/fledge.gradle"), "versionCode = 1\n", "0.0.0 is Android's lowest versionCode"
  end

  def test_a_phones_project_needs_an_identifier_and_its_icons
    root = script_app("icon \"icons/app\"\n")

    _, err, status = build("android", root)

    assert_equal 1, status
    assert_equal "fledge android project: #{File.join(root, 'fledge.kdl')}: an Android app needs an identifier, the reverse-DNS name the " \
      "system and its store know the app by, such as identifier \"com.example.Hello\"\n", err
    File.write(File.join(root, "fledge.kdl"), "identifier \"com.example.Hello\"\nicon \"icons/app\"\n")
    _, err, = build("android", root)
    assert_equal "fledge android project: the icon icons/app-48.png does not exist. fledge.kdl's icon names the icon's files without an " \
      "extension, as Briefcase's does. Android apps take one PNG of each size, -48, -72, -96, -144, -192, one for each screen density.\n", err
    refute_path_exists File.join(@dir, "dist/Hello-android")
  end

  # A phone's message suggests the identifier a windowed app's does: Flathub's
  # for a gemspec whose homepage is on GitHub.
  def test_a_phones_identifier_suggestion_follows_the_gemspecs_github_homepage
    root = gem_project(dependencies: {}, locked: [], platforms: %w[ruby arm64-darwin x86_64-linux])
    File.write(File.join(root, "fledge.kdl"), "")
    gemspec = File.join(root, "my_app.gemspec")
    File.write(gemspec, File.read(gemspec).sub("spec.summary", "spec.homepage = \"https://github.com/setdef/my_app\"\n  spec.summary"))

    _, err, status = build("android", File.join(root, "exe/my_app"))

    assert_equal 1, status
    assert_match(/an Android app needs an identifier, .* such as identifier "io\.github\.setdef\.MyApp"\n\z/, err)
  end

  # The suggestion is what Android, iOS, and a Linux desktop all take: ASCII
  # letters and digits, a letter first in each element.
  def test_a_phones_identifier_suggestion_holds_only_what_every_system_takes
    {
      "my-app" => "com.example.myapp",
      "my_app" => "com.example.myapp",
      "Café Ünï" => "com.example.CafeUni",
      "2048" => "com.example.App2048",
    }.each do |name, suggestion|
      root = script_app("name #{name.inspect}\n")
      _, err, status = build("android", root)
      assert_equal 1, status
      assert_match(/such as identifier #{Regexp.escape(suggestion.inspect)}\n\z/, err, name)
    end
  end

  def test_a_phones_suggestion_drops_a_hyphen_from_the_github_owner
    assert_match(/such as identifier "io\.github\.myorg\.MyApp"\n\z/, android_error_for_owner("my-org"))
  end

  def test_a_phones_suggestion_leaves_a_github_owner_that_starts_with_a_digit
    assert_match(/such as identifier "com\.example\.MyApp"\n\z/, android_error_for_owner("1password"))
  end

  # What `fledge android project` prints for a gem whose gemspec's
  # homepage is on GitHub under +owner+, with no identifier.
  def android_error_for_owner(owner)
    root = gem_project(dependencies: {}, locked: [], platforms: %w[ruby arm64-darwin x86_64-linux])
    File.write(File.join(root, "fledge.kdl"), "")
    gemspec = File.join(root, "my_app.gemspec")
    File.write(gemspec, File.read(gemspec).sub("spec.summary", "spec.homepage = \"https://github.com/#{owner}/my_app\"\n  spec.summary"))
    build("android", File.join(root, "exe/my_app"))[1]
  end

  def test_android_refuses_an_identifier_it_cannot_take
    root = script_app("identifier \"com.example.my-app.2d\"\n")

    _, err, status = build("android", root)

    assert_equal 1, status
    assert_equal "fledge android project: #{File.join(root, 'fledge.kdl')}: Android takes com.example.my-app.2d for no applicationId: each " \
      "part between its dots must begin with a letter and hold only letters, digits, and underscores, such as " \
      "com.example.my_app.a2d\n", err
  end

  def test_each_phones_project_is_written_where_fledge_says
    root = script_app("identifier \"com.example.Hello\"\n")

    _, err, status = build("android", root, host: "aarch64-linux")
    assert_equal [
      1,
      "fledge android project: An Android app is built with the Android SDK, which Google supports on macOS, Windows, " \
        "and x86-64 Linux, and this computer is aarch64-linux. Build it on arm64-darwin, x86_64-linux, x64-mingw-ucrt.\n",
], [status, err]
    assert_equal 0, build("android", root, host: "arm64-darwin-24").last
  end

  # A project written off a Mac is copied to one, and built there.
  def test_an_ios_project_is_written_off_a_mac_and_says_what_to_do_next
    root = script_app("identifier \"com.example.Hello\"\n")

    %w[x86_64-linux aarch64-linux x64-mingw-ucrt].each do |host|
      out, err, status = build("ios", root, host:)

      assert_equal [
        0,
        "#{absolute('dist/Hello-ios')}\n",
        "fledge ios project: To build the app, copy #{absolute('dist/Hello-ios')} to a Mac, and open Hello.xcodeproj there in Xcode.\n",
      ], [status, out, err], host
    end
  end

  # A project written on Windows holds the lines of one written elsewhere.
  def test_an_ios_project_holds_no_carriage_return
    root = script_app("identifier \"com.example.Hello\"\n")

    _, err, status = build("ios", root, host: "x64-mingw-ucrt")

    assert_equal 0, status, err
    project = File.join(@dir, "dist/Hello-ios")
    files = %w[
      fledge/fledge.cfg
      fledge.symlinks
      Libraries/ios-arm64/fledge.links
      Hello.xcodeproj/project.pbxproj
      Hello.xcodeproj/xcshareddata/xcschemes/Hello.xcscheme
      fledge-frameworks.sh
      Host/main.m
      Host/Info.plist
]
    assert_empty files.select { |file| File.binread(File.join(project, file)).include?("\r") }
  end

  # Windows keeps no link as a Mac does, so an iOS project written there
  # takes the project's links from git, as git records them.
  def test_an_ios_project_written_on_windows_lists_the_links_git_records
    root = script_app("identifier \"com.example.Hello\"\n")
    File.write(File.join(root, "again.rb"), "main.rb")
    FakeRepo.git(root, "init", "--quiet")
    FakeRepo.git(root, "add", ".")
    blob = FakeRepo.git(root, "hash-object", "-w", "again.rb").strip
    FakeRepo.git(root, "update-index", "--cacheinfo", "120000,#{blob},again.rb")

    _, err, status = build("ios", root, host: "x64-mingw-ucrt")

    assert_equal 0, status, err
    assert_equal "app/again.rb\tmain.rb\n", File.binread(File.join(@dir, "dist/Hello-ios/fledge.symlinks"))
    refute_path_exists File.join(@dir, "dist/Hello-ios/fledge/app/again.rb")
  end

  # The project may be copied by a means that keeps no symbolic link, so it
  # lists the app's links, which the build phase makes again.
  def test_an_ios_project_lists_the_apps_links_and_holds_none
    skip "this computer may make no symbolic link" if Gem.win_platform?
    root = script_app("identifier \"com.example.Hello\"\n")
    File.symlink("main.rb", File.join(root, "again.rb"))
    File.symlink("/nowhere", File.join(root, "away"))

    _, err, status = build("ios", root)

    assert_equal 0, status, err
    project = File.join(@dir, "dist/Hello-ios")
    assert_empty Dir.glob("**/*", File::FNM_DOTMATCH, base: project).select { |file| File.symlink?(File.join(project, file)) }
    assert_equal "app/again.rb\tmain.rb\napp/away\t/nowhere\n", File.read(File.join(project, "fledge.symlinks"))
  end

  def test_an_ios_project_is_written_with_the_slices_ruby_and_the_apps_icon_and_needs_no_xcodegen
    root = script_app(<<~KDL, icons: [Fledge::Icon::IOS])
      name "My App"
      identifier "com.example.MyApp"
      version "1.2.3.pre.4"
      icon "icons/app"
    KDL

    out, err, status = HiddenProgram.hide("xcodegen") { build("ios", root, host: "arm64-darwin-24") }

    project = File.join(@dir, "dist", "My App-ios")
    assert_equal [0, "#{absolute('dist/My App-ios')}\n", ""], [status, out, err]
    %w[Debug Release].each do |configuration|
      settings = app_settings(project, "My App").fetch(configuration)
      assert_equal ["My App", "com.example.MyApp", "1.2.3", "1.2.3", "AppIcon"],
        settings.values_at("PRODUCT_NAME", "PRODUCT_BUNDLE_IDENTIFIER", "MARKETING_VERSION", "CURRENT_PROJECT_VERSION",
          "ASSETCATALOG_COMPILER_APPICON_NAME")
    end
    assert_equal "PNG 1024", File.read(File.join(project, "Host/Assets.xcassets/AppIcon.appiconset/AppIcon.png"))
    assert_path_exists File.join(project, "Host/PrivacyInfo.xcprivacy")
    assert_equal "# stdlib\n", File.read(File.join(project, "OutfittedRuby.xcframework/ios-arm64-simulator/lib/ruby/stdlib.rb"))
    assert_equal "puts 'hi'\n", File.read(File.join(project, "fledge/app/main.rb"))
    assert_equal "# Written by fledge ios project: what this app's program runs.\n", File.read(File.join(project, "fledge/fledge.cfg")).lines.first
    refute_path_exists File.join(project, "fledge/lib"), "the build copies each slice's Ruby, so ROOT holds none of its own"
    assert_includes File.read(File.join(project, "fledge-frameworks.sh")), "ditto \"$ruby/include\" \"$root/include\"\n", "mkmf finds Ruby's headers"
    assert_path_exists File.join(project, "FledgeRuby/fledge_ruby.c"), "the project compiles Fledge's C"
    pbxproj = File.read(File.join(project, "My App.xcodeproj/project.pbxproj"))
    assert_includes pbxproj, 'shellScript = "/bin/sh \\"$PROJECT_DIR/fledge-frameworks.sh\\"";'
    assert_equal %w[FledgeRuby Host], pbxproj.scan(/isa = PBXFileSystemSynchronizedRootGroup;.*?path = (\w+);/m).flatten.sort
    refute_path_exists File.join(project, "project.yml"), "nothing reads XcodeGen's spec"
    refute_path_exists File.join(project, "fledge-spec.yml")
  end

  def test_an_ios_projects_file_names_only_objects_it_holds
    root = script_app("identifier \"com.example.Hello\"\n")

    _, err, status = build("ios", root, host: "arm64-darwin-24")

    assert_equal 0, status, err
    pbxproj = read("dist/Hello-ios/Hello.xcodeproj/project.pbxproj")
    held = xcode_objects(pbxproj).keys
    assert_empty pbxproj.scan(/\b\h{24}\b/).uniq - held
    scheme = read("dist/Hello-ios/Hello.xcodeproj/xcshareddata/xcschemes/Hello.xcscheme")
    assert_empty scheme.scan(/BlueprintIdentifier = "(\h{24})"/).flatten - held
  end

  # The project file quotes a name as JSON does, and the scheme as XML
  # does.
  def test_an_ios_apps_name_is_quoted_in_its_project_and_scheme
    root = script_app(%(identifier "com.example.Hello"\nname "Caf\u00e9's $M & Co"\n))

    _, err, status = build("ios", root, host: "arm64-darwin-24")

    assert_equal 0, status, err
    name = "Caf\u00e9's $M & Co"
    project = File.join(@dir, "dist", "#{name}-ios")
    assert_equal name, app_settings(project, name).fetch("Debug").fetch("PRODUCT_NAME")
    scheme = File.read(File.join(project, "#{name}.xcodeproj/xcshareddata/xcschemes/#{name}.xcscheme"), encoding: Encoding::UTF_8)
    assert_includes scheme, "BuildableName = \"Caf\u00e9&apos;s $M &amp; Co.app\""
  end

  # CURRENT_PROJECT_VERSION is the app's CFBundleVersion, which the App
  # Store compares: the project's build, or else the version's numbers,
  # while MARKETING_VERSION, which a person sees, stays the version's.
  def test_an_ios_apps_build_number_is_its_current_project_version
    root = script_app(%(identifier "com.example.MyApp"\nversion "1.2.3"\nbuild "1.2.417"\n))

    _, err, status = build("ios", root, host: "arm64-darwin-24")

    assert_equal 0, status, err
    settings = app_settings(File.join(@dir, "dist", "Hello-ios"), "Hello").fetch("Release")
    assert_equal %w[1.2.3 1.2.417], settings.values_at("MARKETING_VERSION", "CURRENT_PROJECT_VERSION")
  end

  # Every app's Ruby runs on the main thread, whatever its kind, as under
  # ruby main.rb, so every app's main thread has the 64 MB stack Ruby
  # had on a thread of its own, and the project switches nothing by kind.
  def test_every_ios_apps_main_thread_has_rubys_stack_whatever_its_kind
    settings = %w[console windowed].map do |kind|
      root = script_app("identifier \"com.example.Hello\"\nkind #{kind}\n")
      _, err, status = build("ios", root, host: "arm64-darwin-24")
      assert_equal 0, status, err
      base = app_settings(File.join(@dir, "dist/Hello-ios"), "Hello").fetch("Debug")
      FileUtils.rm_rf(File.join(@dir, "dist"))
      base.values_at("GCC_PREPROCESSOR_DEFINITIONS", "OTHER_LDFLAGS", "ENABLE_DEBUG_DYLIB")
    end
    assert_equal [[nil, ["$(inherited)", "-Wl,-stack_size,0x4000000"], "NO"]] * 2, settings
  end

  def test_an_ios_app_without_an_icon_has_no_asset_catalog
    root = script_app("identifier \"com.example.Hello\"\n")

    _, err, status = build("ios", root, host: "arm64-darwin-24")

    assert_equal 0, status, err
    refute_path_exists File.join(@dir, "dist/Hello-ios/Host/Assets.xcassets")
    assert_equal "", app_settings(File.join(@dir, "dist/Hello-ios"), "Hello").fetch("Debug").fetch("ASSETCATALOG_COMPILER_APPICON_NAME")
  end

  # XcodeGen writes the project of a host with a project.yml, from Fledge's
  # spec; the two ways must build one app, so their settings are the same.
  def test_an_ios_projects_settings_are_the_ones_xcodegen_writes_from_fledges_spec
    needs_xcodegen
    root = script_app("identifier \"com.example.Hello\"\nicon \"icons/app\"\nios {\n    host \"host/ios\"\n}\n", icons: [Fledge::Icon::IOS])
    host_files(root, "host/ios", { "project.yml" => "include: [fledge-spec.yml]\n" })
    written = [["host/ios", "#{root}/fledge.kdl"], [nil, nil]].map do |host, _|
      File.write(File.join(root, "fledge.kdl"), "identifier \"com.example.Hello\"\nicon \"icons/app\"\n") unless host
      _, err, status = build("ios", root, host: "arm64-darwin-24")
      assert_equal 0, status, err
      project = File.join(@dir, "dist/Hello-ios")
      %w[Hello FledgeRuby].map { |target| app_settings_of(project, target) }.tap { FileUtils.rm_rf(File.join(@dir, "dist")) }
    end

    assert_equal(*written)
  end

  # The settings of the project's two configurations and of +target+'s,
  # less the folder of an XCFramework that XcodeGen adds to the search for
  # frameworks, which Xcode needs no more than the XCFramework's reference.
  private def app_settings_of(project, target)
    xcode_settings(File.read(File.join(project, "Hello.xcodeproj/project.pbxproj")), target)
      .transform_values { |settings| settings.except("FRAMEWORK_SEARCH_PATHS") }
  end

  def test_a_phones_gems_are_pure_ruby_set_up_by_bundler_with_force_ruby_platform
    pure = FakeGem.build(@gems, "pure", "1.0.0")
    linux = FakeGem.build(@gems, "dual", "2.0.0", platform: "x86_64-linux-gnu")
    source = FakeGem.build(@gems, "dual", "2.0.0")
    root = gem_project(dependencies: { "pure" => ">= 0", "dual" => ">= 0" }, locked: [pure, linux, source],
      platforms: %w[ruby arm64-darwin x86_64-linux aarch64-linux x64-mingw-ucrt])

    out, err, status = build("android", root)

    assert_equal [0, "#{absolute('dist/MyApp-android')}\n"], [status, out], err
    gems = File.join(@dir, "dist/MyApp-android/fledge/lib/ruby/gems/4.1.0+5")
    assert_path_exists File.join(gems, "gems/pure-1.0.0/lib/pure.rb")
    assert_path_exists File.join(gems, "gems/dual-2.0.0/lib/dual.rb"), "a gem with a build for Linux ships its ruby one"
    refute_path_exists File.join(gems, "gems/dual-2.0.0-x86_64-linux-gnu")
    assert_equal "#{Fledge::Bundle::SETTINGS}BUNDLE_WITHOUT: \"\"\nBUNDLE_WITH: \"\"\nBUNDLE_ONLY: \"\"\nBUNDLE_FORCE_RUBY_PLATFORM: \"true\"\n", read("dist/MyApp-android/fledge/app/.bundle/config")
    assert_equal "# Written by fledge android project: what this app's program runs.\nentry = exe/my_app\ngemfile = Gemfile\n" \
      "identifier = com.example.MyApp\n", read("dist/MyApp-android/fledge/fledge.cfg")
  end

  # A gem with no extension that carries a library built for desktop
  # Linux, which its Ruby would open from fledge.zip on the phone, keeps
  # the Android app from shipping, named as a desktop's build names it.
  def test_an_android_app_whose_gem_carries_a_library_for_desktop_linux_cannot_ship
    drawn = FakeGem.build(@gems, "drawn", "1.0.0", files: { "lib/drawn.rb" => "", "lib/libdrawn.x86_64.so" => Binaries.elf(needed: %w[libc.so.6]) })
    root = gem_project(dependencies: { "drawn" => ">= 0" }, locked: [drawn], platforms: %w[ruby arm64-darwin x86_64-linux aarch64-linux x64-mingw-ucrt])

    _, err, status = build("android", root)

    assert_equal [
      1,
      [
        "fledge android project: MyApp can't ship for android:",
        "fledge android project:   drawn 1.0.0's lib/libdrawn.x86_64.so needs libc.so.6, which neither Android, nor Fledge's runtime, nor the " \
          "app's own native libraries provide, so the app could not load it on a phone. Build the gem so that it carries the library, " \
          "or links it statically.",
          ],
], [status, err.lines.map(&:chomp).grep_v(/\ADownloading /)]
    refute_path_exists File.join(@dir, "dist/MyApp-android")
  end

  def test_a_phone_says_first_how_to_lock_a_gem_the_runtime_carries_at_another_version
    carried = Fledge::Entry.file("lib/ruby/gems/4.1.0+5/specifications/fiddle-1.1.9.gemspec", "# fiddle\n")
    FakeRuntime.write_mobile(@runtimes, Fledge::MobilePlatform.find("android"), extra: [carried])
    fiddle = FakeGem.build(@gems, "fiddle", "1.0.0", extensions: ["ext/fiddle/CMakeLists.txt"],
      files: { "ext/fiddle/CMakeLists.txt" => "# cmake\n", "lib/fiddle.rb" => "" })
    root = gem_project(dependencies: { "fiddle" => ">= 0" }, locked: [fiddle], platforms: %w[ruby arm64-darwin x86_64-linux aarch64-linux x64-mingw-ucrt])

    _, err, status = build("android", root)

    assert_equal 1, status
    lines = err.lines.map(&:chomp).grep_v(/\ADownloading /)
    assert_match(/\Afledge android project: Fledge's Ruby carries fiddle at version 1\.1\.9, .* run fledge bundle update fiddle /, lines[0])
    assert_equal "fledge android project: MyApp can't ship for android:", lines[1]
  end

  # A gemspec that names a bare CMakeLists.txt is refused by name before
  # anything compiles, whether or not this computer has an NDK. One that
  # names a Rakefile is built (test/mobile_extensions_test.rb, and
  # test/integration/mobile_extensions_build_test.rb with a phone's runtime).
  def test_a_phone_needs_the_lockfile_to_lock_ruby_and_refuses_extensions_no_extconf_or_rakefile_builds
    native = FakeGem.build(@gems, "native", "1.0.0", extensions: ["ext/native/CMakeLists.txt"],
      files: { "ext/native/CMakeLists.txt" => "# cmake\n", "lib/native.rb" => "" })
    root = gem_project(dependencies: { "native" => ">= 0" }, locked: [native])

    _, err, status = build("android", root)
    assert_equal [1, "fledge android project: #{root}/Gemfile.lock locks no gems for android. Run fledge bundle lock --add-platform ruby, then build again.\n"],
      [status, err]

    gem_project(dependencies: { "native" => ">= 0" }, locked: [native], platforms: %w[ruby arm64-darwin x86_64-linux aarch64-linux x64-mingw-ucrt])
    _, err, status = build("android", root)
    assert_equal 1, status
    assert_equal [
      "fledge android project: MyApp can't ship for android:",
      "fledge android project:   native 1.0.0 has an extension built by ext/native/CMakeLists.txt, and Fledge compiles for android only " \
        "extensions that an extconf.rb or a Rakefile builds (an extconf.rb may run CMake first). Leave it out of the app's android " \
        "build (gem \"native\", platforms: [...] in the Gemfile), or ask its author for an extconf.rb.",
    ], err.lines.map(&:chomp).grep_v(/\ADownloading /)
    refute_path_exists File.join(@dir, "dist/MyApp-android")
  end

  # A gem with an extension goes to the phone's compiler, which needs the
  # phone's toolchain: an Android NDK, which this build's settings give no
  # place to look for.
  def test_an_android_build_of_a_gem_with_an_extension_needs_an_ndk
    native = FakeGem.build(@gems, "native", "1.0.0", extensions: ["ext/native/extconf.rb"],
      files: { "ext/native/extconf.rb" => "require 'mkmf'\n", "lib/native.rb" => "" })
    root = gem_project(dependencies: { "native" => ">= 0" }, locked: [native], platforms: %w[ruby arm64-darwin x86_64-linux aarch64-linux x64-mingw-ucrt])

    _, err, status = build("android", root)

    assert_equal 1, status
    assert_match(/^fledge android project: .*NDK/, err)
    refute_path_exists File.join(@dir, "dist/MyApp-android")
  end

  def test_a_gem_with_no_ruby_build_says_so
    linux = FakeGem.build(@gems, "binary", "1.0.0", platform: "x86_64-linux-gnu")
    root = gem_project(dependencies: { "binary" => ">= 0" }, locked: [linux], platforms: %w[ruby arm64-darwin x86_64-linux aarch64-linux x64-mingw-ucrt])

    _, err, status = build("android", root)

    assert_equal [
      1,
      "fledge android project: #{root}/Gemfile.lock locks no build of binary for android, only for x86_64-linux-gnu. If binary has " \
        "one, run fledge bundle lock --add-platform ruby, then build again.\n",
], [status, err]
  end

  # The files in android's host replace Fledge's at the same paths, or join
  # them, before Fledge fills its marks, and the build says which of Fledge's
  # it replaced. ios's host is not android's to check.
  def test_an_android_hosts_files_replace_fledges_and_join_them
    root = script_app("identifier \"com.example.Hello\"\nandroid {\n    host \"host/android\"\n}\nios {\n    host missing\n}\n")
    activity = "src/main/java/org/setdef/fledge/host/MainActivity.java"
    host_files(root, "host/android", {
      activity => "// the host's own\n",
      "src/main/java/org/libsdl/app/SDLActivity.java" => "// SDL's\n",
      "build.gradle" => "applicationId = '@@APPLICATION_ID@@'\nuseLegacyPackaging = true\n",
    })

    out, err, status = build("android", root)

    assert_equal [0, "#{absolute('dist/Hello-android')}\n", "host/android replaces Fledge's build.gradle, #{activity}\n"], [status, out, err]
    assert_equal "// the host's own\n", read("dist/Hello-android", activity)
    assert_equal "// SDL's\n", read("dist/Hello-android/src/main/java/org/libsdl/app/SDLActivity.java")
    assert_equal "applicationId = 'com.example.Hello'\nuseLegacyPackaging = true\n", read("dist/Hello-android/build.gradle"),
      "Fledge fills its marks in the host's copy"
    assert_includes read("dist/Hello-android/settings.gradle"), "rootProject.name = 'Hello'", "what the host leaves is Fledge's"
    assert_path_exists File.join(@dir, "dist/Hello-android/fledge/app/main.rb")
    refute_path_exists File.join(@dir, "dist/Hello-android/fledge/app/host/android"), "the host is the project's, not the app's"
  end

  # A host's file, folder, or link takes the place of Fledge's at its path
  # whatever either of them is, and the build says what it replaced.
  def test_a_hosts_file_folder_or_link_takes_the_place_of_whatever_fledge_has_at_its_path
    return if Gem.win_platform?

    root = script_app("identifier \"com.example.Hello\"\nandroid {\n    host \"host/android\"\n}\n")
    host_files(root, "host/android", {
"host-build.gradle" => "apply from: 'fledge.gradle'\n",
"gradle.properties/kept" => "// a folder\n",
"settings.gradle" => "// a file\n",
"src/main" => "// a file in place of a folder\n",
})
    host = File.join(root, "host/android")
    File.symlink("host-build.gradle", File.join(host, "build.gradle"))
    File.symlink("src", File.join(host, "gradle"))
    File.symlink("nowhere", File.join(host, "gradlew"))

    out, err, status = build("android", root)

    assert_equal [0, "#{absolute('dist/Hello-android')}\n"], [status, out], err
    assert_equal "host/android replaces Fledge's build.gradle, gradle, gradle.properties, gradlew, settings.gradle, src/main\n", err
    project = File.join(@dir, "dist/Hello-android")
    assert_equal ["host-build.gradle", "src", "nowhere"], %w[build.gradle gradle gradlew].map { |path| File.readlink(File.join(project, path)) }
    assert_equal "// a folder\n", File.read(File.join(project, "gradle.properties/kept"))
    assert_equal ["// a file\n", "// a file in place of a folder\n"], %w[settings.gradle src/main].map { |path| File.read(File.join(project, path)) }
    assert_path_exists File.join(project, "fledge/app/main.rb")
  end

  # What a gem's host may not hold, the project's own may, as it always
  # has: the developer wrote it.
  def test_a_hosts_files_in_the_projects_fledge_folder_replace_the_apps
    root = script_app("identifier \"com.example.Hello\"\nandroid {\n    host \"host/android\"\n}\n")
    host_files(root, "host/android", { "fledge/fledge.cfg" => "entry = other.rb\n", "fledge/lib/ruby/added.rb" => "# added\n" })

    out, err, status = build("android", root)

    assert_equal [0, "#{absolute('dist/Hello-android')}\n", "host/android replaces Fledge's fledge/fledge.cfg\n"], [status, out, err]
    assert_equal "entry = other.rb\n", read("dist/Hello-android/fledge/fledge.cfg")
    assert_equal "# added\n", read("dist/Hello-android/fledge/lib/ruby/added.rb")
    assert_path_exists File.join(@dir, "dist/Hello-android/fledge/app/main.rb")
  end

  # The files Fledge reads of the host's after it lays the host over the
  # project are its to refuse, naming the host's file, when they are not
  # files.
  def test_a_hosts_build_gradle_that_is_a_folder_or_a_link_to_nothing_is_refused
    return if Gem.win_platform?

    [-> (path) { FileUtils.mkdir_p(path) }, -> (path) { File.symlink("nowhere", path) }].each do |make|
      root = script_app("identifier \"com.example.Hello\"\nandroid {\n    host \"host/android\"\n}\n")
      FileUtils.mkdir_p(File.join(root, "host/android"))
      make.call(File.join(root, "host/android/build.gradle"))

      _, err, status = build("android", root)

      assert_equal [
        1,
        "host/android replaces Fledge's build.gradle\nfledge android project: Hello can't ship for android:\nfledge android " \
          "project:   host/android/build.gradle is not a file, and Gradle builds the project from the file build.gradle, which applies " \
          "fledge.gradle.\n",
], [status, err]
      refute_path_exists File.join(@dir, "dist/Hello-android")
      FileUtils.rm_rf(File.join(@dir, "hello"))
    end
  end

  # Fledge writes the app's icon over what the host has at its path, and
  # refuses a project whose host left it no folder to write it in.
  def test_an_icon_replaces_the_hosts_file_at_its_path_and_a_hosts_file_in_its_folder_is_refused
    return if Gem.win_platform?

    root = script_app("identifier \"com.example.Hello\"\nicon \"icons/app\"\nandroid {\n    host \"host/android\"\n}\n",
      icons: Fledge::Icon::ANDROID.values)
    host_files(root, "host/android", { "src/main/res/mipmap-hdpi/ic_launcher.png/kept" => "a folder\n" })
    assert_equal 0, build("android", root).last
    assert_equal "PNG 72", read("dist/Hello-android/src/main/res/mipmap-hdpi/ic_launcher.png")

    in_the_way = File.join(root, "host/android/src/main/res/mipmap-mdpi")
    [-> { File.symlink("nowhere", in_the_way) }, -> { File.write(in_the_way, "a file\n") }].each do |make|
      make.call
      _, err, status = build("android", root)
      assert_equal [
        1,
        "fledge android project: host/android/src/main/res/mipmap-mdpi is in the way of the app's icon, which fledge " \
          "writes to src/main/res/mipmap-mdpi/ic_launcher.png. Make it a folder fledge can write the icon into, or take it out of the " \
          "host, or leave the icon out of fledge.kdl.\n",
], [status, err.lines.last(1).join]
      File.delete(in_the_way)
    end
  end

  # What fledge writes and deletes after it lays the host over the project
  # stays in the project, where the host can hold a link to anywhere.
  def test_nothing_is_written_or_deleted_where_a_hosts_links_lead
    return if Gem.win_platform?

    held = {
      "AndroidManifest.xml" => "@@NAME@@\n",
      "res/values/strings.xml" => "@@NAME@@\n",
      "res/mipmap-hdpi/ic_launcher.png" => "theirs",
      "Assets.xcassets/theirs.png" => "theirs",
      "main.m" => "int main(void) { return 0; }\n",
      "list" => "theirs",
      "project.pbxproj" => "theirs",
    }
    {
      ["android", "src/main", ""] => "host/android/src/main is a link, and fledge writes src/main/AndroidManifest.xml in the project itself. Take the link out of the host.",
      ["ios", "Host", ""] => nil,
      ["android", "src/main/res/mipmap-hdpi", "res/mipmap-hdpi", "icon"] => "host/android/src/main/res/mipmap-hdpi is in the way of the app's icon, which fledge writes to src/main/res/mipmap-hdpi/ic_launcher.png.",
      ["ios", "Host", "", "icon"] => "host/ios/Host is in the way of the app's icon, which fledge writes to Host/Assets.xcassets/AppIcon.appiconset/AppIcon.png.",
      ["ios", "fledge.symlinks", "list"] => "host/ios/fledge.symlinks is a link, and fledge writes fledge.symlinks in the project itself. Take the link out of the host.",
      ["ios", "Hello.xcodeproj/xcshareddata", ""] => "host/ios/Hello.xcodeproj/xcshareddata is a link, and fledge writes Hello.xcodeproj/xcshareddata/xcschemes/Hello.xcscheme in the project itself. Take the link out of the host.",
    }.each do |(phone, link, target, icon), refusal|
      outside = File.join(Dir.mktmpdir("outside", @dir), "folder")
      host_files(@dir, outside.delete_prefix("#{@dir}/"), held)
      root = script_app("identifier \"com.example.Hello\"\n#{'icon "icons/app"' if icon}\n#{phone} {\n    host \"host/#{phone}\"\n}\n",
        icons: icon ? [Fledge::Icon::IOS, *Fledge::Icon::ANDROID.values] : [])
      FileUtils.mkdir_p(File.dirname(File.join(root, "host", phone, link)))
      File.symlink(File.join(outside, target), File.join(root, "host", phone, link))

      _, err, status = build(phone, root, host: "arm64-darwin-24")

      assert_equal held, Dir.glob("**/*", base: outside).select { |path| File.file?(File.join(outside, path)) }.to_h { |path| [path, File.read(File.join(outside, path))] }
        .slice(*held.keys), "#{phone} #{link}: #{err}"
      assert_empty Dir.glob("**/*", base: outside).select { |path| File.file?(File.join(outside, path)) } - held.keys, "#{phone} #{link}"
      assert_equal 1, status, "#{phone} #{link}: #{err}" if refusal
      assert_includes err, refusal if refusal
      FileUtils.rm_rf([File.join(@dir, "hello"), File.join(@dir, "dist")])
    end
  end

  # XcodeGen reads the host's project.yml, and refuses one that is not a
  # file in its own words, which fledge prints.
  def test_an_ios_hosts_project_yml_that_is_a_folder_or_a_link_to_nothing_is_refused_by_xcodegen
    needs_xcodegen
    return if Gem.win_platform?

    [-> (path) { FileUtils.mkdir_p(path) }, -> (path) { File.symlink("nowhere", path) }].each do |make|
      root = script_app("identifier \"com.example.Hello\"\nios {\n    host \"host/ios\"\n}\n")
      FileUtils.mkdir_p(File.join(root, "host/ios"))
      make.call(File.join(root, "host/ios/project.yml"))

      _, err, status = build("ios", root, host: "arm64-darwin-24")

      assert_equal 1, status
      assert_match(%r{\Ahost/ios replaces Fledge's project.yml\nfledge ios project: xcodegen failed [^\n]*\nfledge ios project: (Parsing project spec failed|No project spec found)}, err)
      FileUtils.rm_rf(File.join(@dir, "hello"))
    end
  end

  def test_an_ios_hosts_file_where_the_icon_goes_is_refused
    root = script_app("identifier \"com.example.Hello\"\nicon \"icons/app\"\nios {\n    host \"host/ios\"\n}\n", icons: [Fledge::Icon::IOS])
    host_files(root, "host/ios", { "Host" => "a file\n" })

    _, err, status = build("ios", root, host: "arm64-darwin-24")

    assert_equal [
      1,
      "host/ios replaces Fledge's Host\nfledge ios project: host/ios/Host is in the way of the app's icon, which fledge writes " \
        "to Host/Assets.xcassets/AppIcon.appiconset/AppIcon.png. Make it a folder fledge can write the icon into, or take it out of the " \
        "host, or leave the icon out of fledge.kdl.\n",
], [status, err]
  end

  # Every app's Ruby runs on Android's main thread, whatever its kind, as
  # under ruby main.rb, and the activity shows nothing of its own.
  def test_every_android_apps_ruby_starts_on_the_main_thread_whatever_its_kind
    activities = %w[console windowed].map do |kind|
      root = script_app("identifier \"com.example.Hello\"\nkind #{kind}\n")
      assert_equal 0, build("android", root).last
      read("dist/Hello-android/src/main/java/org/setdef/fledge/host/MainActivity.java").tap { FileUtils.rm_rf(File.join(@dir, "dist")) }
    end

    assert_equal 1, activities.uniq.size, "the kind changes nothing"
    assert_includes activities.first, "FledgeRuby.startAppOnMainThread(this, "
    refute_match(/FledgeRuby\.startApp\(|setContentView/, activities.first)
  end

  def test_a_phones_host_must_be_a_folder_in_the_project
    root = script_app("identifier \"com.example.Hello\"\nandroid {\n    host \"host/android\"\n}\n")

    _, err, status = build("android", root)

    assert_equal [1, "fledge android project: #{File.join(root, 'fledge.kdl')}: android's host, host/android, is not a folder in the project\n"],
      [status, err]
    refute_path_exists File.join(@dir, "dist/Hello-android")
    return if Gem.win_platform?

    FileUtils.mkdir_p([File.join(@dir, "elsewhere"), File.join(root, "host")])
    File.symlink(File.join(@dir, "elsewhere"), File.join(root, "host/android"))
    _, err, = build("android", root)
    assert_equal "fledge android project: #{File.join(root, 'fledge.kdl')}: android's host, host/android, is not a folder in the project\n", err
  end

  # On iOS the host's files are in place before XcodeGen writes the
  # project, so a host's project.yml is the one XcodeGen reads. It
  # includes Fledge's fledge-spec.yml and holds only what the host adds,
  # which XcodeGen merges in: a setting beside Fledge's, and a linker
  # flag after Fledge's.
  def test_an_ios_hosts_project_yml_adds_to_fledges_spec
    needs_xcodegen
    root = script_app("identifier \"com.example.Hello\"\nios {\n    host \"host/ios\"\n}\n")
    host_files(root, "host/ios", {
      "Host/main.m" => "int main(void) { return 0; }\n",
      "project.yml" => <<~YAML,
        include:
          - fledge-spec.yml
        targets:
          @@NAME@@:
            settings:
              base:
                FLEDGE_HOST_TEST: YES
                OTHER_LDFLAGS: [-lz]
      YAML
    })

    out, err, status = build("ios", root, host: "arm64-darwin-24")

    assert_equal [0, "#{absolute('dist/Hello-ios')}\n", "host/ios replaces Fledge's Host/main.m, project.yml\n"], [status, out, err]
    assert_equal "int main(void) { return 0; }\n", read("dist/Hello-ios/Host/main.m")
    pbxproj = read("dist/Hello-ios/Hello.xcodeproj/project.pbxproj")
    assert_includes pbxproj, "FLEDGE_HOST_TEST = YES;"
    assert_includes pbxproj, "PRODUCT_BUNDLE_IDENTIFIER = com.example.Hello;"
    assert_match(/OTHER_LDFLAGS = \(\s*"\$\(inherited\)",\s*"-Wl,-stack_size,0x4000000",\s*"-lz",\s*\);/, pbxproj)
    assert_includes pbxproj, "/* Copy Ruby and the app */"
  end

  # XcodeGen takes a host's single OTHER_LDFLAGS in place of Fledge's
  # list, without a word, and the app would lose the main thread's
  # stack, so fledge refuses such a host before XcodeGen runs.
  def test_an_ios_host_that_would_replace_fledges_linker_flags_is_refused
    root = script_app("identifier \"com.example.Hello\"\nios {\n    host \"host/ios\"\n}\n")
    host_files(root, "host/ios", {
      "project.yml" => "include: [fledge-spec.yml]\ntargets:\n  @@NAME@@:\n    settings:\n      base:\n        OTHER_LDFLAGS: -ObjC\n",
    })

    _, err, status = build("ios", root, host: "arm64-darwin-24")

    assert_equal [
      1,
      "host/ios replaces Fledge's project.yml\nfledge ios project: host/ios/project.yml gives " \
        "targets.Hello.settings.base.OTHER_LDFLAGS in place of fledge-spec.yml's, and XcodeGen would leave out fledge's values: " \
        "give a list where fledge-spec.yml has a list, and a mapping where it has a mapping, without :REPLACE, so that XcodeGen " \
        "adds yours to fledge's\n",
], [status, err]
    refute_path_exists File.join(@dir, "dist/Hello-ios")
  end

  # fledge-spec.yml is Fledge's, written into every project, so a host's
  # copy of it, which would go stale as Fledge's runtime changes, is
  # refused before anything is written.
  def test_an_ios_host_that_holds_fledges_spec_is_refused
    root = script_app("identifier \"com.example.Hello\"\nios {\n    host \"host/ios\"\n}\n")
    host_files(root, "host/ios", { "fledge-spec.yml" => "name: Hello\n" })

    _, err, status = build("ios", root, host: "arm64-darwin-24")

    assert_equal [
      1,
      "fledge ios project: host/ios/fledge-spec.yml: a host must not replace fledge-spec.yml, which fledge writes into " \
        "every project for the project's other files to include. Remove it from host/ios, and add to it from the host's other " \
        "files instead.\n",
], [status, err]
    refute_path_exists File.join(@dir, "dist/Hello-ios")
  end

  # FledgeRuby is a target of the project, so a host's copy of a template
  # from before it, which lists FledgeRuby.xcframework, names a framework
  # the runtime does not hold.
  def test_an_ios_hosts_copy_of_the_template_that_lists_fledgerubys_xcframework_is_refused
    spec = File.read(File.join(Fledge::MobileProject::TEMPLATES, "ios", "fledge-spec.yml"))

    assert_equal "host/ios/project.yml: Hello depends on FledgeRuby.xcframework, which the runtime does not hold. This file is a copy of " \
      "fledge's template: in its place, write a project.yml with include: [fledge-spec.yml] and only what your host adds",
      refusal_of_ios_host(spec.sub("      - target: FledgeRuby\n", "      - framework: FledgeRuby.xcframework\n"))
  end

  # A host that includes Fledge's part may list the XCFramework for a
  # target of its own, which depends on the target FledgeRuby instead.
  def test_an_including_ios_host_whose_target_lists_fledgerubys_xcframework_is_told_to_name_the_target
    assert_equal "host/ios/project.yml: Widget depends on FledgeRuby.xcframework, which the runtime does not hold. In place of the line " \
      "- framework: FledgeRuby.xcframework, write - target: FledgeRuby", refusal_of_ios_host(including_host("Widget"))
  end

  # The app's own target gets FledgeRuby from Fledge's part already.
  def test_an_including_ios_host_whose_app_lists_fledgerubys_xcframework_is_told_to_take_it_out
    assert_equal "host/ios/project.yml: Hello depends on FledgeRuby.xcframework, which the runtime does not hold. Take the line " \
      "- framework: FledgeRuby.xcframework out: fledge-spec.yml gives Hello FledgeRuby already", refusal_of_ios_host(including_host("Hello"))
  end

  private def including_host(target)
    "include:\n  - fledge-spec.yml\ntargets:\n  #{target}:\n    dependencies:\n      - framework: FledgeRuby.xcframework\n"
  end

  # What fledge ios project says of a host whose project.yml is +yml+,
  # which it refuses, without the command's name.
  private def refusal_of_ios_host(yml)
    root = script_app("identifier \"com.example.Hello\"\nios {\n    host \"host/ios\"\n}\n")
    host_files(root, "host/ios", { "project.yml" => yml })

    _, err, status = build("ios", root, host: "arm64-darwin-24")

    assert_equal 1, status, err
    refute_path_exists File.join(@dir, "dist/Hello-ios")
    err[/^fledge ios project: (.*)\n\z/, 1]
  end

  # FledgeRuby.framework links Outfit's OutfittedRuby.framework, so an app
  # that embeds the first without the second would stop as it starts.
  def test_an_ios_host_that_builds_fledgeruby_without_embedding_outfittedruby_is_refused
    root = script_app("identifier \"com.example.Hello\"\nios {\n    host \"host/ios\"\n}\n")
    spec = File.read(File.join(Fledge::MobileProject::TEMPLATES, "ios", "fledge-spec.yml"))
    dependency = "      - framework: OutfittedRuby.xcframework\n        embed: true\n"
    said = "host/ios replaces Fledge's project.yml\nfledge ios project: host/ios/project.yml builds FledgeRuby, which links " \
      "OutfittedRuby.xcframework, into an app that does not embed it: add - framework: OutfittedRuby.xcframework with embed: true " \
      "to the app's target\n"

    ["", dependency.sub("true", "false")].each do |instead|
      host_files(root, "host/ios", { "project.yml" => spec.sub(dependency, instead) })

      _, err, status = build("ios", root, host: "arm64-darwin-24")

      assert_equal [1, said], [status, err]
    end
  end

  def test_the_version_code_grows_with_the_version
    assert_equal [1, 1000, 1_002_003, 2_100_000_000], %w[0.0.0 0.1.0.pre.1 1.2.3 2100.0.0].map { |version|
      Fledge::MobileProject::Android.version_code(version)
    }
    error = assert_raises(Fledge::Error) { Fledge::MobileProject::Android.version_code("1.1000.0") }
    assert_equal "Android needs a whole-number versionCode no greater than 2100000000, which Fledge makes from the version's " \
      "numbers, three digits each, and 1.1000.0 does not fit", error.message
  end

  # A build of one number is the versionCode as it is; two or three are
  # made into one as a version's are, so "1.2.417" is 1002417, with each
  # number after the first below 1,000.
  def test_the_version_code_is_the_build_when_the_project_gives_one
    android = Fledge::MobileProject::Android
    assert_equal [417, 1_002_417, 5_417_000, 2_100_000_000], %w[417 1.2.417 5.417 2100000000].map { |build| android.version_code("1.2.3", build:) }
    assert_equal 1_002_003, android.version_code("1.2.3", build: nil)
  end

  def test_a_build_android_cannot_take_is_refused_with_the_reason
    android = Fledge::MobileProject::Android
    one = "fledge.kdl's build %s is no versionCode Android takes: a build of one number is the code as it is, and Android takes a whole number from 1 to 2100000000"
    many = "fledge.kdl's build %s is no versionCode Android takes: Fledge makes the code of a build of two or three numbers from the major times 1,000,000, " \
      "plus the minor times 1,000, plus the patch, so the minor and the patch are at most 999 and the code is from 1 to 2100000000"
    {
      "0" => one,
      "000" => one,
      "2100000001" => one,
      "99999999999" => one,
      "0.0" => many,
      "0.0.0" => many,
      "1.1000.0" => many,
      "1.0.1000" => many,
      "2100.0.1" => many,
    }.each do |build, message|
      error = assert_raises(Fledge::Error, build) { android.version_code("1.2.3", build:) }
      assert_equal format(message, build.inspect), error.message
    end
  end

  def test_an_android_project_takes_its_version_code_from_the_build
    root = script_app(%(identifier "com.example.Hello"\nversion "1.2.3"\nbuild "417"\n))

    _, err, status = build("android", root)

    assert_equal 0, status, err
    assert_includes read("dist/Hello-android/fledge.gradle"), "versionCode = 417\n"
    assert_includes read("dist/Hello-android/fledge.gradle"), "versionName = '1.2.3'"
  end

  # An Android extension built as a file goes to each ABI's jniLibs as
  # libfledgeext.FEATURE.so, and fledge.links names where a desktop has
  # its file. No library named libfledgeext.so is among them.
  def test_an_android_extension_built_as_a_file_is_a_native_library_named_for_its_feature
    project = android_project_with_library("adder/adder")

    library = File.join(project, "src/main/jniLibs/x86_64/libfledgeext.adder.adder.so")
    assert_equal "ELF adder", File.read(library)
    refute_path_exists File.join(project, "src/main/jniLibs/x86_64/libfledgeext.so")
    assert_equal "#{FakeRuntime::ANDROID_LINKS}x86_64\tlibfledgeext.adder.adder.so\tapp/gems/adder/lib/adder/adder.so\n#{RAKE_LINKS}",
      File.read(File.join(project, "fledge/fledge.links"))
    refute_includes File.read(File.join(project, "src/main/java/org/setdef/fledge/host/MainActivity.java")), "loadLibrary"
  end

  # What the host replaced of the native libraries fledge put in the
  # project can't be judged, which is refused in a sentence that names it,
  # not a backtrace.
  def test_an_android_host_that_replaces_a_native_library_fledge_built_is_refused
    {
      "src/main/jniLibs" => ["src/main/jniLibs/x86_64 is not a folder", "adder's adder/adder.so"],
      "src/main/jniLibs/x86_64/libfledgeext.adder.adder.so/kept" => [
        "src/main/jniLibs/x86_64/libfledgeext.adder.adder.so is not a file",
        "adder's adder/adder.so",
],
    }.each do |path, (broken, what)|
      error = assert_raises(Fledge::Error) { android_project_with_library("adder/adder", host: { path => "x\n" }) }

      assert_equal "Hello can't ship for android:\n  #{broken}, so fledge can't tell whether #{what} would load. " \
        "Take what replaces it out of the host.", error.message
      refute_path_exists File.join(@dir, "dist", "Hello-android")
      FileUtils.rm_rf(File.join(@dir, "hello"))
    end
  end

  # An extension built as a file loads only from the native libraries
  # the package installer extracts, which a build.gradle that sets
  # useLegacyPackaging = false, as Fledge's template did before 0.13.0,
  # keeps it from extracting, and so does one that sets nothing, since
  # the Android Gradle plugin's default for a minSdk of 23 or later
  # keeps them stored: a host's copy that does either is refused, naming
  # the file, the extension, and the line to set, and one that says
  # true, in any of Groovy's ways, builds.
  # (A host's build.gradle with false and no such extension builds:
  # test_an_android_hosts_files_replace_fledges_and_join_them.)
  def test_an_android_host_that_keeps_native_libraries_stored_cannot_ship_an_extension_built_as_a_file
    gradle = "android {\n    packaging {\n        jniLibs {\n            useLegacyPackaging = false\n        }\n    }\n}\n"
    error = assert_raises(Fledge::Error) { android_project_with_library("adder/adder", host: { "build.gradle" => gradle }) }

    assert_equal "Hello can't ship for android:\n  host/android/build.gradle sets useLegacyPackaging = false, so the package " \
      "installer extracts none of the app's native libraries, and adder's extension adder/adder and Ruby's own extensions and " \
      "encodings, which Ruby loads from among " \
      "them, would not load on a phone. Set useLegacyPackaging = true in its packaging { jniLibs { } } block, as fledge.gradle " \
      "does.", error.message
    refute_path_exists File.join(@dir, "dist", "Hello-android")

    log = StringIO.new
    kept = "android {\n    packagingOptions.jniLibs.useLegacyPackaging true\n}\n/* Fledge's template said\n   useLegacyPackaging = false until 0.13.0 */\n"
    assert_path_exists android_project_with_library("adder/adder", host: { "build.gradle" => kept }, log:)
    assert_equal "host/android replaces Fledge's build.gradle\n", log.string

    error = assert_raises(Fledge::Error) { android_project_with_library("adder/adder", host: { "build.gradle" => "android {\n}\n" }) }
    assert_equal "Hello can't ship for android:\n  host/android/build.gradle sets no useLegacyPackaging for its native " \
      "libraries, and for a minSdk of 23 or later the Android Gradle plugin then keeps them stored, so the package installer " \
      "extracts none of them, and adder's extension adder/adder and Ruby's own extensions and encodings, which Ruby loads from " \
      "among them, would not load on a phone. " \
      "Apply fledge.gradle after the Android Gradle plugin, as fledge's build.gradle does (apply from: 'fledge.gradle'), or " \
      "add useLegacyPackaging = true in a packaging { jniLibs { } } block.", error.message
    refute_path_exists File.join(@dir, "dist", "Hello-android")
  end

  # A host's build.gradle that applies Fledge's fledge.gradle holds only
  # what the host adds, and Gradle runs fledge.gradle's
  # useLegacyPackaging = true where the host applies it: a false before
  # that line gives way to it, and a false after it is refused.
  def test_an_android_hosts_build_gradle_applies_fledges_and_adds_to_it
    applied = "plugins {\n    id 'com.android.application'\n}\n\napply from: 'fledge.gradle'\n"
    adds = "\nandroid {\n    defaultConfig {\n        minSdk = 35\n    }\n}\n"
    off = "android.packaging.jniLibs.useLegacyPackaging = false\n"
    log = StringIO.new

    project = android_project_with_library("adder/adder", host: { "build.gradle" => "#{applied}#{adds}" }, log:)
    assert_equal "#{applied}#{adds}", File.read(File.join(project, "build.gradle"))
    assert_includes File.read(File.join(project, "fledge.gradle")), "useLegacyPackaging = true"
    assert_equal "host/android replaces Fledge's build.gradle\n", log.string
    assert_path_exists android_project_with_library("adder/adder", host: { "build.gradle" => applied.sub("apply", "#{off}apply") })

    error = assert_raises(Fledge::Error) { android_project_with_library("adder/adder", host: { "build.gradle" => "#{applied}#{off}" }) }
    assert_match(%r{\n  host/android/build\.gradle sets useLegacyPackaging = false, .* as fledge\.gradle does\.\z}, error.message)
  end

  # fledge.gradle is Fledge's, written into every project, so a host's
  # copy of it is refused before anything is written.
  def test_an_android_host_that_holds_fledges_script_is_refused
    root = script_app("identifier \"com.example.Hello\"\nandroid {\n    host \"host/android\"\n}\n")
    host_files(root, "host/android", { "fledge.gradle" => "android {\n}\n" })

    _, err, status = build("android", root)

    assert_equal [
      1,
      "fledge android project: host/android/fledge.gradle: a host must not replace fledge.gradle, which fledge " \
        "writes into every project for the project's other files to include. Remove it from host/android, and add to it from " \
        "the host's other files instead.\n",
], [status, err]
    refute_path_exists File.join(@dir, "dist/Hello-android")
  end

  # Ruby's own extensions and encodings are among every Android app's
  # native libraries, so an app with no compiled gem of its own is
  # refused a host's copy that keeps them stored too; with 0.17.0's
  # runtime, which links them into its library and lists none in its
  # fledge.links, the same app builds.
  def test_an_android_host_that_keeps_native_libraries_stored_cannot_ship_rubys_own_extensions
    root = script_app("identifier \"com.example.Hello\"\nandroid {\n    host \"host/android\"\n}\n")
    host_files(root, "host/android", { "build.gradle" => "android {\n    packagingOptions.jniLibs.useLegacyPackaging = false\n}\n" })

    _, err, status = build("android", root)

    assert_equal [
      1,
      "host/android replaces Fledge's build.gradle\nfledge android project: Hello can't ship for android:\n" \
        "fledge android project:   host/android/build.gradle sets useLegacyPackaging = false, so " \
        "the package installer extracts none of the app's native libraries, and Ruby's own extensions and encodings, which Ruby " \
        "loads from among them, would not load on a phone. Set useLegacyPackaging = true in its packaging { jniLibs { } } block, " \
        "as fledge.gradle does.\n",
], [status, err]

    FakeRuntime.write_mobile(@runtimes, Fledge::MobilePlatform.find("android"), links: false)
    out, err, status = build("android", root)

    assert_equal [0, "#{absolute('dist/Hello-android')}\n"], [status, out], err
    assert_equal RAKE_LINKS, read("dist/Hello-android/fledge/fledge.links")
  end

  # The Android Gradle plugin has a useLegacyPackaging for dex files
  # too (DexPackaging), which says nothing of native libraries: a host
  # that sets it after jniLibs', in a block or by its path, builds, and
  # one that sets it alone has set none for its native libraries, and is
  # refused.
  def test_an_android_hosts_packaging_of_dex_files_is_not_its_packaging_of_native_libraries
    block = "android {\n    packaging {\n        jniLibs {\n            useLegacyPackaging = true\n        }\n        " \
      "dex {\n            useLegacyPackaging = false\n        }\n    }\n}\n"
    path = "android {\n    packaging.jniLibs.useLegacyPackaging = true\n    packaging.dex.useLegacyPackaging = false\n}\n"
    [block, path].each do |gradle|
      log = StringIO.new
      assert_path_exists android_project_with_library("adder/adder", host: { "build.gradle" => gradle }, log:)
      assert_equal "host/android replaces Fledge's build.gradle\n", log.string
    end

    alone = "android {\n    packaging {\n        dex {\n            useLegacyPackaging = false\n        }\n    }\n}\n"
    error = assert_raises(Fledge::Error) { android_project_with_library("adder/adder", host: { "build.gradle" => alone }) }
    assert_match(%r{\n  host/android/build\.gradle sets no useLegacyPackaging for its native libraries, }, error.message)
  end

  # The package installer extracts only a library whose name has the
  # characters isFilenameSafe takes (AOSP's ApkParsing.cpp).
  def test_an_android_extension_whose_feature_android_cannot_install_is_refused
    error = assert_raises(Fledge::Error) { android_project_with_library("my ext/ext") }

    assert_equal "the extension my ext/ext has a name Android cannot install as a native library: only letters, digits, and + , - . = _",
      error.message
  end

  # A library a gem's Rakefile builds for Ruby's ffi goes to each ABI's
  # jniLibs as libfledgeffi.GEM.PATH.so, named for its gem and its path
  # in the gem, and fledge.links names the path where the gem asks ffi
  # for it. (On iOS it is a framework, which Xcode's tools make:
  # test/ios_libraries_test.rb and the integration tests.)
  def test_an_android_library_for_ffi_that_a_rakefile_built_is_a_native_library_named_for_its_gem_and_path
    project = phone_project_with_ffi_library("android", "x86_64-linux-android", "x86_64", "ext/x86_64-linux/libllhttp-ext.so")

    name = "libfledgeffi.llhttp-ffi.ext.x86_64-linux.libllhttp-ext.so"
    assert_equal "ELF llhttp", File.read(File.join(project, "src/main/jniLibs/x86_64", name))
    assert_equal "#{FakeRuntime::ANDROID_LINKS}x86_64\t#{name}\tlib/ruby/gems/4.1.0+5/gems/llhttp-ffi-0.5.1/ext/x86_64-linux/libllhttp-ext.so\n" \
      "#{RAKE_LINKS}",
      File.read(File.join(project, "fledge/fledge.links"))
  end

  # A library whose path ends in a version, as librdkafka.so.1 would,
  # still ends in .so, which the package installer extracts.
  def test_an_android_library_for_ffi_whose_name_ends_in_a_version_ends_in_so
    project = phone_project_with_ffi_library("android", "x86_64-linux-android", "x86_64", "ext/librdkafka.so.1")

    assert_path_exists File.join(project, "src/main/jniLibs/x86_64/libfledgeffi.llhttp-ffi.ext.librdkafka.so.1.so")
  end

  # Two libraries whose names come out alike in one ABI's folder would
  # overwrite each other: refused, naming both.
  def test_an_android_library_for_ffi_named_as_another_is_refused
    error = assert_raises(Fledge::Error) do
      phone_project_with_ffi_library("android", "x86_64-linux-android", "x86_64", "ext/a.b/lib.so", "ext/a/b.lib.so")
    end

    assert_equal "llhttp-ffi's ext/a.b/lib.so and llhttp-ffi's ext/a/b.lib.so would both be libfledgeffi.llhttp-ffi.ext.a.b.lib.so " \
      "in the Android app's x86_64 libraries", error.message
  end

  # An Android library that needs a library Android offers no app, such
  # as glibc's libc.so.6 a desktop's build linked, or one nothing in the
  # app carries, would fail when Ruby opens it on the phone: the build
  # refuses it, naming the gem and each library, as a desktop's build
  # refuses a gem's file (Fledge::Linkage). One that needs only Android's
  # public libraries builds.
  def test_an_android_library_that_needs_what_no_phone_has_keeps_the_app_from_shipping
    error = assert_raises(Fledge::Error) do
      phone_project_with_ffi_library("android", "x86_64-linux-android", "x86_64", "ext/x86_64-linux/libllhttp-ext.so",
        content: Binaries.elf(needed: %w[libc.so.6 libxml2.so.2]))
    end

    assert_equal [
      "Hello can't ship for android:",
      "  llhttp-ffi's ext/x86_64-linux/libllhttp-ext.so needs libc.so.6 and libxml2.so.2, which neither Android, nor Fledge's " \
        "runtime, nor the app's own native libraries provide, so the app could not load them on a phone. Build the gem so that " \
        "it carries the libraries, or links them statically.",
    ], error.message.lines.map(&:chomp)
    assert_equal ["llhttp-ffi"], error.gems
    refute_path_exists File.join(@dir, "dist", "Hello-android")

    project = phone_project_with_ffi_library("android", "x86_64-linux-android", "x86_64", "ext/x86_64-linux/libllhttp-ext.so",
      content: Binaries.elf(needed: %w[liblog.so libz.so libdl.so libm.so libc.so]))
    assert_path_exists File.join(project, "src/main/jniLibs/x86_64/libfledgeffi.llhttp-ffi.ext.x86_64-linux.libllhttp-ext.so")
  end

  # A compiled file a gem's package holds, which reaches the app inside
  # fledge.zip, where the gem's Ruby opens it by its path, is judged as a
  # desktop's build judges a gem's file, for the ABI of its processor:
  # one built for desktop Linux, as raylib-bindings carries one for each
  # processor, needs glibc's libraries, which no phone has. One that
  # needs only Android's libraries builds, and so does a file another
  # system's loader reads, or one fledge.links puts a native library at.
  def test_an_android_gems_compiled_file_inside_fledge_zip_is_judged_for_its_processor
    gem = "lib/ruby/gems/4.1.0+5/gems/drawn-1.0.0"
    files = {
"lib/libdrawn.x86_64.so" => Binaries.elf(needed: %w[libc.so.6]),
"lib/libdrawn.aarch64.so" => Binaries.elf(needed: %w[libc.so.6 libGLX.so.0], cpu: "aarch64"),
"lib/libdrawn.arm64.dylib" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib]),
"lib/linked.so" => Binaries.elf(needed: %w[libc.so.6 libxml2.so.2]),
}
    error = assert_raises(Fledge::Error) { android_project_with_gem_files(gem, "drawn 1.0.0", files, links: ["#{gem}/lib/linked.so"]) }

    assert_equal [
      "Hello can't ship for android:",
      "  drawn 1.0.0's lib/libdrawn.aarch64.so needs libc.so.6 and libGLX.so.0, which neither Android, nor Fledge's runtime, nor the " \
        "app's own native libraries provide, so the app could not load them on a phone. Build the gem so that it carries the " \
        "libraries, or links them statically.",
      "  drawn 1.0.0's lib/libdrawn.x86_64.so needs libc.so.6, which neither Android, nor Fledge's runtime, nor the app's own native " \
        "libraries provide, so the app could not load it on a phone. Build the gem so that it carries the library, or links it statically.",
    ], error.message.lines.map(&:chomp)
    assert_equal ["drawn 1.0.0"], error.gems

    project = android_project_with_gem_files(gem, "drawn 1.0.0", { "lib/libdrawn.x86_64.so" => Binaries.elf(needed: %w[libc.so]) })
    assert_path_exists File.join(project, "fledge", gem, "lib/libdrawn.x86_64.so")
  end

  # A library the project lists as its Android host's (android
  # host-libraries), which the host's own Gradle dependencies add to the
  # APK, may be needed by a gem's compiled file inside fledge.zip and by
  # a library in jniLibs; one listed that nothing needs is refused, so
  # the list says only what is true.
  def test_an_android_library_may_need_a_library_the_host_adds
    gem = "lib/ruby/gems/4.1.0+5/gems/drawn-1.0.0"
    files = { "lib/libdrawn.x86_64.so" => Binaries.elf(needed: %w[libc.so libSDL3.so]) }
    listed = "identifier \"com.example.Hello\"\nandroid {\n    host-libraries \"libSDL3.so\" \"libgone.so\"\n}\n"
    error = assert_raises(Fledge::Error) { android_project_with_gem_files(gem, "drawn 1.0.0", files, config: listed) }

    assert_equal [
      "Hello can't ship for android:",
      "  fledge.kdl's android host-libraries lists libgone.so, which none of the app's native libraries, nor the gems' compiled " \
        "files, needs beyond what Android, Fledge's runtime, and the app's own native libraries provide. Remove it.",
    ], error.message.lines.map(&:chomp)

    host = "identifier \"com.example.Hello\"\nandroid {\n    host-libraries \"libSDL3.so\"\n}\n"
    project = android_project_with_gem_files(gem, "drawn 1.0.0", files, config: host)
    assert_path_exists File.join(project, "fledge", gem, "lib/libdrawn.x86_64.so")
    FileUtils.rm_rf(File.join(@dir, "dist"))
    project = phone_project_with_ffi_library("android", "x86_64-linux-android", "x86_64", "ext/x86_64-linux/libllhttp-ext.so",
      content: Binaries.elf(needed: %w[libc.so libSDL3.so]), config: host)
    assert_path_exists File.join(project, "src/main/jniLibs/x86_64/libfledgeffi.llhttp-ffi.ext.x86_64-linux.libllhttp-ext.so")
  end

  # What every target's build of a gem left alike in its folder
  # (MobileExtensions::LeftFiles) joins the gem's files in the app, where
  # the gem's Ruby reads it as under bundle exec, and a file the build
  # rewrote takes the place of the gem's own.
  def test_the_files_a_gems_builds_left_alike_join_its_files_in_the_app
    app = Fledge::App.at(script_app("identifier \"com.example.Hello\"\n"))
    gem = "lib/ruby/gems/4.1.0+5/gems/tabled-1.0.0"
    own = [Fledge::Entry.directory(gem), Fledge::Entry.file("#{gem}/lib/tabled.rb", "the gem's own\n")]
    left = [Fledge::Entry.file("#{gem}/data/table.txt", "from the build\n"), Fledge::Entry.file("#{gem}/lib/tabled.rb", "as the build rewrote it\n")]
    built = Fledge::MobileExtensions::Built.new(targets: {}, ndk: nil, left:, apart: {})
    runtime = File.join(@runtimes, FakeRuntime.archive_name(Fledge::MobilePlatform.find("android")))
    project = Fledge::MobileProject::Android.new(app:, runtime:, out: File.join(@dir, "dist"), files: own, extensions: FakeExtensions.new(built)).call

    assert_equal ["from the build\n", "as the build rewrote it\n"], %w[data/table.txt lib/tabled.rb].map { |path| File.read(File.join(project, "fledge", gem, path)) }
  end

  # What each ABI's build of a gem left for itself
  # (MobileExtensions::LeftFiles.apart) is in fledge.zip under
  # .fledge-abi/ABI/, listed in fledge.files, from which the runtime
  # moves the app's own ABI's copy to the path as the app starts; the
  # gem's own file stays at the path for an ABI whose build left it be.
  def test_what_each_abis_build_left_for_itself_is_carried_for_that_abi
    app = Fledge::App.at(script_app("identifier \"com.example.Hello\"\n"))
    gem = "lib/ruby/gems/4.1.0+5/gems/tabled-1.0.0"
    own = [Fledge::Entry.directory(gem), Fledge::Entry.file("#{gem}/data/arch.txt", "the gem's own\n")]
    targets = { "aarch64-linux-android" => "arm64-v8a", "x86_64-linux-android" => "x86_64" }.to_h do |name, abi|
      target = Fledge::MobileExtensions::Target.new(name:, root: @dir, arch_dir: @dir, libdir: @dir, environment: {}, abi:)
      [name, Fledge::MobileExtensions::TargetBuild.new(target:, libraries: [], ffi_libraries: [])]
    end
    apart = { "x86_64-linux-android" => [Fledge::Entry.file("#{gem}/data/arch.txt", "x86_64\n"), Fledge::Entry.file("#{gem}/ext/Makefile", "CC = x86_64\n")] }
    built = Fledge::MobileExtensions::Built.new(targets:, ndk: nil, left: [], apart:)
    runtime = File.join(@runtimes, FakeRuntime.archive_name(Fledge::MobilePlatform.find("android")))
    project = Fledge::MobileProject::Android.new(app:, runtime:, out: File.join(@dir, "dist"), files: own, extensions: FakeExtensions.new(built)).call
    root = File.join(project, "fledge")

    assert_equal "x86_64\t#{gem}/data/arch.txt\nx86_64\t#{gem}/ext/Makefile\n", File.read(File.join(root, "fledge.files"))
    assert_equal ["x86_64\n", "CC = x86_64\n"], %w[data/arch.txt ext/Makefile].map { |path| File.read(File.join(root, ".fledge-abi/x86_64", gem, path)) }
    assert_equal "the gem's own\n", File.read(File.join(root, gem, "data/arch.txt"))
    refute_path_exists File.join(root, ".fledge-abi/arm64-v8a")
  end

  # A gem whose extconf.rb builds only a library for Ruby's ffi, as
  # sassc's builds libsass, leaves nothing to link into an iOS app, which
  # then has no dependency but the runtime's, and an empty list of
  # libraries for each slice, which the build phase can tell from a list
  # that is missing.
  def test_an_ios_app_whose_gems_built_no_extension_links_none
    app = Fledge::App.at(script_app("identifier \"com.example.Hello\"\n"))
    target = Fledge::MobileExtensions::Target.new(name: "ios-arm64", root: @dir, arch_dir: @dir, libdir: @dir, environment: {}, abi: nil)
    build = Fledge::MobileExtensions::TargetBuild.new(target:, libraries: [], ffi_libraries: [])
    built = Fledge::MobileExtensions::Built.new(targets: { target.name => build }, ndk: nil, left: [], apart: {})
    runtime = File.join(@runtimes, FakeRuntime.archive_name(Fledge::MobilePlatform.find("ios")))
    tools = []
    run = Fledge::Command.method(:run)
    Fledge::Command.define_singleton_method(:run) do |*command, **options|
      next run.call(*command, **options) if command.first == Fledge::Archive.tar

      tools << command.first.to_s
      ""
    end
    project = begin
      Fledge::MobileProject::IOS.new(app:, runtime:, out: File.join(@dir, "dist"), extensions: FakeExtensions.new(built)).call
    ensure
      Fledge::Command.define_singleton_method(:run, run)
    end

    assert_empty tools
    assert_equal ["$(inherited)", "-Wl,-stack_size,0x4000000"], app_settings(project, "Hello").fetch("Debug").fetch("OTHER_LDFLAGS")
    lists = Dir.glob("*/*", base: File.join(project, "Libraries")).sort
    assert_equal %w[ios-arm64-simulator/fledge.links ios-arm64/fledge.links], lists
    assert_equal ["", ""], lists.map { |list| File.read(File.join(project, "Libraries", list)) }
  end

  # A gem's extension built as a file goes, for each slice, among the
  # libraries the build phase makes frameworks of, with a line for each
  # path where a desktop has it, at which nothing of the gem's is left:
  # the project holds no link, and runs no tool of Xcode's on it.
  def test_an_ios_extension_built_as_a_file_is_listed_for_the_build_phase
    path = "app/gems/adder/lib/adder/adder.bundle"
    app = Fledge::App.at(script_app("identifier \"com.example.Hello\"\n"))
    project = ios_project(app, { "adder" => path })

    name = "fledgeext.adder.adder.bundle"
    %w[ios-arm64 ios-arm64-simulator].each do |slice|
      assert_equal "Mach-O adder", File.read(File.join(project, "Libraries", slice, name))
      assert_equal "#{name}\t#{path}\n", File.read(File.join(project, "Libraries", slice, "fledge.links"))
    end
    assert_empty Dir.glob(File.join(project, "**", "*"), File::FNM_DOTMATCH).select { |file| File.symlink?(file) }
    assert_equal ["$(inherited)", "-Wl,-stack_size,0x4000000"], app_settings(project, "Hello").fetch("Debug").fetch("OTHER_LDFLAGS")
  end

  # A library from outside the gems, which the app's host may call, is
  # linked into the app, and listed with no path, since no gem looks for it.
  def test_an_ios_app_links_the_libraries_its_host_may_call
    app = Fledge::App.at(script_app("identifier \"com.example.Hello\"\n"))
    library = Fledge::MobileExtensions::ForeignLibrary.new(gem: "sdl_demo", file: "libSDL3.a", path: File.join(@dir, "fledgelib.SDL3"), links: [])
    File.write(library.path, "Mach-O SDL")

    project = ios_project(app, {}, foreign_libraries: [library])

    flags = app_settings(project, "Hello").fetch("Debug").fetch("OTHER_LDFLAGS")
    assert_equal "\"$(PROJECT_DIR)/Libraries/$(FLEDGE_SLICE)/fledgelib.SDL3\"", flags.last
    assert_equal "fledgelib.SDL3\t\n", File.read(File.join(project, "Libraries", "ios-arm64", "fledge.links"))
  end

  # A link in the app on the way to a library's path would have the build
  # phase write its link wherever the folder leads.
  def test_an_ios_app_with_a_link_on_the_way_to_a_librarys_path_is_refused
    root = script_app("identifier \"com.example.Hello\"\n")
    File.symlink(@dir, File.join(root, "vendored"))
    app = Fledge::App.at(root)

    error = assert_raises(Fledge::Error) { ios_project(app, { "adder" => "app/vendored/adder.bundle" }) }

    assert_equal "app/vendored/adder.bundle is a library's path, and app/vendored on the way to it is a link: make it a folder", error.message
  end

  # Writes the iOS project of the app +app+, whose gems built an extension
  # for each name of +extensions+, at its path there, and the libraries
  # +foreign_libraries+, and returns its folder.
  private def ios_project(app, extensions, foreign_libraries: [])
    built = Fledge::MobileExtensions::Built.new(targets: %w[ios-arm64 ios-arm64-simulator].to_h do |slice|
      target = Fledge::MobileExtensions::Target.new(name: slice, root: @dir, arch_dir: @dir, libdir: @dir, environment: {}, abi: nil)
      libraries = extensions.map do |gem, path|
        shared = File.join(@dir, "#{gem}.bundle")
        File.write(shared, "Mach-O #{gem}")
        Fledge::MobileExtensions::Library.new(gem:, feature: "#{gem}/#{gem}", path: shared, flags: [], links: [path])
      end
      [slice, Fledge::MobileExtensions::TargetBuild.new(target:, libraries:, ffi_libraries: [], foreign_libraries:)]
    end, ndk: nil, left: [], apart: {})
    runtime = File.join(@runtimes, FakeRuntime.archive_name(Fledge::MobilePlatform.find("ios")))
    run = Fledge::Command.method(:run)
    Fledge::Command.define_singleton_method(:run) do |*command, **options|
      (command.first == Fledge::Archive.tar) ? run.call(*command, **options) : ""
    end
    begin
      Fledge::MobileProject::IOS.new(app:, runtime:, out: File.join(@dir, "dist"), extensions: FakeExtensions.new(built)).call
    ensure
      Fledge::Command.define_singleton_method(:run, run)
    end
  end

  # Writes +phone+'s project for a script app whose one gem's Rakefile
  # built a library for ffi, each of +files+ in llhttp-ffi 0.5.1, holding
  # +content+, for the target +name+ (+abi+ on Android), and returns its
  # folder.
  private def phone_project_with_ffi_library(phone, name, abi, *files, content: "ELF llhttp", config: "identifier \"com.example.Hello\"\n")
    app = Fledge::App.at(script_app(config))
    shared = File.join(@dir, "llhttp.so")
    File.binwrite(shared, content)
    target = Fledge::MobileExtensions::Target.new(name:, root: @dir, arch_dir: @dir, libdir: @dir, environment: {}, abi:)
    libraries = files.map do |file|
      Fledge::MobileExtensions::FfiLibrary.new(gem: "llhttp-ffi", file:, path: shared, links: ["lib/ruby/gems/4.1.0+5/gems/llhttp-ffi-0.5.1/#{file}"])
    end
    build = Fledge::MobileExtensions::TargetBuild.new(target:, libraries: [], ffi_libraries: libraries)
    built = Fledge::MobileExtensions::Built.new(targets: { target.name => build }, ndk: nil, left: [], apart: {})
    runtime = File.join(@runtimes, FakeRuntime.archive_name(Fledge::MobilePlatform.find(phone)))
    project = (phone == "ios") ? Fledge::MobileProject::IOS : Fledge::MobileProject::Android
    project.new(app:, runtime:, out: File.join(@dir, "dist"), extensions: FakeExtensions.new(built)).call
  end

  # Writes an Android project for a script app whose one gem, +label+,
  # is in +folder+ of the Ruby root with +files+ (each path in the gem
  # and its content), and whose runtime's fledge.links names each of
  # +links+, and returns its folder.
  private def android_project_with_gem_files(folder, label, files, links: [], config: "identifier \"com.example.Hello\"\n")
    app = Fledge::App.at(script_app(config))
    entries = [Fledge::Entry.directory(folder), *files.map { |path, content| Fledge::Entry.file("#{folder}/#{path}", content) }]
    runtime = File.join(@runtimes, FakeRuntime.archive_name(Fledge::MobilePlatform.find("android")))
    unless links.empty?
      runtime = File.join(@dir, "linked", File.basename(runtime))
      FileUtils.mkdir_p(File.dirname(runtime))
      FakeRuntime.write_mobile(File.dirname(runtime), Fledge::MobilePlatform.find("android"),
        more_links: links.map { |link| "x86_64\tlibfledgeffi.linked.so\t#{link}\n" }.join)
    end
    Fledge::MobileProject::Android.new(app:, runtime:, out: File.join(@dir, "dist"), files: entries, gem_folders: { folder => label }).call
  end

  # Writes an Android project for a script app whose one extension,
  # +feature+, was built as a file for x86_64, with +host+'s files, by
  # path, in its host/android, when it has any, saying to +log+ what it
  # says, and returns its folder.
  private def android_project_with_library(feature, host: {}, log: nil)
    config = "identifier \"com.example.Hello\"\n"
    config += "android {\n    host \"host/android\"\n}\n" unless host.empty?
    root = script_app(config)
    host_files(root, "host/android", host)
    app = Fledge::App.at(root)
    shared = File.join(@dir, "adder.so")
    File.write(shared, "ELF adder")
    target = Fledge::MobileExtensions::Target.new(name: "x86_64-linux-android", root: @dir, arch_dir: @dir, libdir: @dir, environment: {}, abi: "x86_64")
    library = Fledge::MobileExtensions::Library.new(gem: "adder", feature:, path: shared, flags: [], links: ["app/gems/adder/lib/#{feature}.so"])
    build = Fledge::MobileExtensions::TargetBuild.new(target:, libraries: [library], ffi_libraries: [])
    built = Fledge::MobileExtensions::Built.new(targets: { target.name => build }, ndk: nil, left: [], apart: {})
    runtime = File.join(@runtimes, FakeRuntime.archive_name(Fledge::MobilePlatform.find("android")))
    Fledge::MobileProject::Android.new(app:, runtime:, out: File.join(@dir, "dist"), extensions: FakeExtensions.new(built),
      host: Fledge::MobileProject::Host.for(app, Fledge::MobilePlatform.find("android")), log:).call
  end
end
