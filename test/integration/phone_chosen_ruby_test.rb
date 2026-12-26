# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/android"
require_relative "../support/chosen_ruby_project"
require_relative "../support/ios"
require_relative "../../tasks/mobile_parity"
require "open3"
require "rbconfig"

# fledge ios run and fledge android run, of a project that chose a release of
# Outfit's that its Fledge's kits were not tested with (issue 659): on one
# whose files are laid out as the tested one's are, on the default runtime,
# and on one whose aren't, on the opt-in runtime. The gem's extension
# compiles on this computer's Ruby of the same release. The runtimes are in
# FLEDGE_RUNTIME_DIR or tmp/runtime, as tasks/chosen_rubies.rb leaves them,
# and the test skips or fails as test/integration/phone_test_command_test.rb
# does.
class PhoneChosenRubyTest < Minitest::Test
  include AndroidRequired
  include ChosenRubyProject
  include IOSRequired

  ROOT = File.expand_path("../..", __dir__)

  # Which runtime of a phone each pin is tried on.
  RELEASES = { "laid-out-alike" => false, "laid-out-otherwise" => true }.freeze

  # The status shows that the program ran to its end.
  MAIN = <<~'RUBY'
    require "census"
    puts "On #{RUBY_DESCRIPTION[/\A\S+ \S+/]}, #{Census.count_of('the cat saw the hat', 'the')} of the"
    $stdout.flush
    exit 7
  RUBY

  def setup
    @runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../../tmp/runtime", __dir__))
    @dir = Fledge::LongPath.of(Dir.mktmpdir)
    ChosenRubies.write_sums(File.join(@dir, "home"))
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_an_iphone_app_runs_on_a_chosen_ruby
    @missing = :ios_missing
    lacking("Xcode builds an iOS app on a Mac only") unless Fledge::Platform.local.name == "arm64-darwin"
    RELEASES.each { |pin, opt_in| archive(release(pin), Fledge::MobilePlatform.find("ios"), @runtimes, opt_in:) }
    device = simulator("iPhone")

    RELEASES.each { |pin, opt_in| assert_runs_on(pin, "ios", "-d", device.udid, opt_in:) }
  end

  def test_an_android_app_runs_on_a_chosen_ruby
    @missing = :android_missing
    lacking("no Android device or emulator: set ANDROID_SERIAL, as bin/android-emulator does") unless ENV["ANDROID_SERIAL"]

    RELEASES.each { |pin, opt_in| assert_runs_on(pin, "android", opt_in:) }
  ensure
    system("adb", "uninstall", "com.setdef.fledge.PhoneChosen", out: File::NULL, err: File::NULL) if ENV["ANDROID_SERIAL"]
  end

  def lacking(message)
    public_send(@missing, message)
  end

  private def assert_runs_on(pin, phone, *options, opt_in:)
    release = release(pin)
    name = archive(release, Fledge::MobilePlatform.find(phone), @runtimes, opt_in:)
    root = write_project(File.join(@dir, pin), release.choice, opt_in:, files: { "main.rb" => MAIN }, config: "name PhoneChosen\nidentifier \"com.setdef.fledge.PhoneChosen\"\n")
    out, err, status = fledge(phone, "run", *options, "-o", File.join(@dir, "#{pin}-dist"), root)

    assert_equal 7, status.exitstatus, "#{pin}:\n#{out}\n#{err}"
    assert_includes out, "On ruby #{version(name)}, 2 of the\n"
    assert_includes err, "Building on #{release.choice}, Ruby "
    notices = Dir.glob("#{pin}-dist/**/NOTICES.txt", base: @dir).map { |path| File.read(File.join(@dir, path)) }

    assert notices.any? { |text| text.include?("#{release.choice.url}/#{name.delete_suffix('.tar.gz')}.notices.txt") }, "the app's notices give the release"
  end

  private def fledge(*)
    env = { "FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1", "XDG_CACHE_HOME" => File.join(@dir, "home") }
    Open3.capture3(env, RbConfig.ruby, "-I", File.join(ROOT, "lib"), File.join(ROOT, "exe", "fledge"), *, chdir: ROOT)
  end
end
