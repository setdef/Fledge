# frozen_string_literal: true

require_relative "test_helper"
require "digest"
require "yaml"

# The phones fledge build writes projects for, where each is
# built, and the pins of the tools their projects name, which must be the
# ones Fledge's runtimes are built and checked with (runtime/sources.yml).
class MobilePlatformTest < Minitest::Test
  SOURCES = YAML.safe_load_file(File.expand_path("../runtime/sources.yml", __dir__)).fetch("mobile")
  ANDROID = File.join(Fledge::MobileProject::TEMPLATES, "android")

  def test_ios_and_android_are_the_phones
    assert_equal %w[ios android], Fledge::MobilePlatform.names
    assert_equal "ios", Fledge::MobilePlatform.find("ios").to_s
    assert_nil Fledge::MobilePlatform.find("x86_64-linux")
    assert_nil Fledge::MobilePlatform.find("")
  end

  # A phone's Bundler resolves its lockfile with force_ruby_platform, so
  # the lockfile must lock ruby, and a desktop's never does.
  def test_a_phones_gems_are_ruby_ones
    android = Fledge::MobilePlatform.find("android")
    assert_equal [["ruby"], true, false], [android.lockfile_names, android.force_ruby_platform?, android.windows?]
    refute_predicate Fledge::Platform.find("arm64-darwin"), :force_ruby_platform?
  end

  def test_each_phones_app_is_built_where_its_tools_run
    {
      "ios" => %w[arm64-darwin],
      "android" => %w[arm64-darwin x86_64-linux x64-mingw-ucrt],
    }.each do |phone, hosts|
      Fledge::Platform.names.each do |host|
        check = -> { Fledge::MobilePlatform.find(phone).check_build_host(Fledge::Platform.find(host)) }
        hosts.include?(host) ? check.call : assert_raises(Fledge::Error, "#{phone} on #{host}", &check)
      end
    end
  end

  # Writing an iOS project runs no tool of Apple's.
  def test_an_ios_project_is_written_on_every_computer_and_an_android_one_where_its_tools_run
    Fledge::Platform.names.each do |host|
      platform = Fledge::Platform.find(host)
      Fledge::MobilePlatform.find("ios").check_host(platform)
      android = -> { Fledge::MobilePlatform.find("android").check_host(platform) }
      Fledge::MobilePlatform::HOSTS.fetch("android").include?(host) ? android.call : assert_raises(Fledge::Error, host, &android)
    end
  end

  def test_an_ios_project_written_off_a_mac_says_what_to_do_next
    ios, android = Fledge::MobilePlatform.names.map { |name| Fledge::MobilePlatform.find(name) }
    step = -> (phone, host) { phone.next_step(Fledge::Platform.find(host), folder: "dist/Hello-ios", app: "Hello") }

    said = "To build the app, copy dist/Hello-ios to a Mac, and open Hello.xcodeproj there in Xcode."
    assert_equal [said, said], %w[x86_64-linux x64-mingw-ucrt].map { |host| step.call(ios, host) }
    assert_equal [nil, nil], [step.call(ios, "arm64-darwin"), step.call(android, "x86_64-linux")]
  end

  def test_the_android_project_pins_the_gradle_and_plugin_the_runtime_is_built_with
    gradle = SOURCES.fetch("gradle")
    wrapper = File.read(File.join(ANDROID, "gradle/wrapper/gradle-wrapper.properties"))
    assert_includes wrapper, "distributionUrl=#{gradle.fetch('url').sub(':', '\\:')}\n"
    assert_includes wrapper, "distributionSha256Sum=#{gradle.fetch('sha256')}\n"
    assert_equal gradle.fetch("wrapper_sha256"), Digest::SHA256.file(File.join(ANDROID, "gradle/wrapper/gradle-wrapper.jar")).hexdigest
    assert_equal SOURCES.fetch("agp"), Fledge::MobileProject::Android::AGP
    assert_path_exists File.join(ANDROID, "gradlew.bat")
  end

  # A phone's project gets the wrapper by copying the template with its mode,
  # which is the mode git records, since Windows keeps no executable bit and
  # File.executable? is false there for a file with no extension.
  def test_the_android_template_keeps_gradles_wrapper_executable_in_git
    root = File.expand_path("..", __dir__)
    entry = IO.popen(["git", "ls-files", "-s", "--", "lib/fledge/templates/android/gradlew"], chdir: root, &:read)

    assert_equal "100755", entry.split.first
  end

  # The privacy manifest names a category for each API Apple requires a
  # reason for that Fledge's Ruby imports (the macOS leg checks
  # the imports of each built app against PRIVACY_APIS).
  def test_the_privacy_manifest_has_a_reason_for_each_category_ruby_needs
    manifest = File.read(File.join(Fledge::MobileProject::TEMPLATES, "ios/Host/PrivacyInfo.xcprivacy"))
    {
      "NSPrivacyAccessedAPICategoryFileTimestamp" => "C617.1",
      "NSPrivacyAccessedAPICategorySystemBootTime" => "35F9.1",
    }.each do |category, reason|
      assert_match(%r{<string>#{category}</string>\s*<key>NSPrivacyAccessedAPITypeReasons</key>\s*<array>\s*<string>#{reason}</string>},
        manifest)
    end
  end

  def test_a_phone_names_the_command_that_writes_its_project
    assert_equal ["fledge ios project", "fledge android project"], Fledge::MobilePlatform.names.map { |name| Fledge::MobilePlatform.find(name).project_command }
  end

  # The command line says which command ran, so a file in the project
  # must not send its reader to fledge build, which writes no project.
  def test_a_template_names_no_command_but_its_phones
    Fledge::MobilePlatform.names.each do |name|
      Dir.glob(File.join(Fledge::MobileProject::TEMPLATES, name, "**", "*"), File::FNM_DOTMATCH).select { |path| File.file?(path) }.each do |path|
        text = File.binread(path)
        next unless text.match?(/written by fledge/i)

        refute_includes text, "fledge build", path
        assert_match(/written by fledge #{name} project/i, text, path)
      end
    end
  end
end
