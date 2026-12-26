# frozen_string_literal: true

require_relative "../test_helper"
require "open3"
require_relative "../support/ios"
require_relative "../../tasks/mobile_parity"

# Whether the signature of an iOS app that Xcode builds again is still
# one after the app changed: fledge build writes the app's Xcode project,
# xcodebuild builds it for the Simulator, signing it ad hoc, and again in
# the same folders after a line of the program changed in the project,
# after a build that failed once the app had changed, and after a gem was
# taken out; and whether a build with no change leaves it alone. Without the runtime or Xcode it skips,
# and fails instead where FLEDGE_REQUIRE_IOS is set.
class IOSSignatureTest < Minitest::Test
  include IOSRequired

  NAME = "SignedAgain"

  # A path gem with an extension, so that the app carries a framework of a
  # gem's.
  GEM = {
    "ext/tabled/extconf.rb" => "require \"mkmf\"\ncreate_makefile(\"tabled/tabled\")\n",
    "ext/tabled/tabled.c" => <<~C,
      #include <ruby.h>
      void Init_tabled(void) { rb_define_module("Tabled"); }
    C
    "lib/tabled.rb" => "require \"tabled/tabled\"\n",
  }.freeze

  def setup
    @dir = Fledge::LongPath.of(Dir.mktmpdir)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_every_build_leaves_a_valid_signature_and_an_unchanged_one_the_last
    ios_missing("Xcode builds an iOS app on a Mac only") unless Fledge::Platform.local.name == "arm64-darwin"
    project = write_project(gem: true)
    stop = stoppable(project)
    assert_signed build(project)

    change_program(project)
    assert_signed build(project)
    # Xcode writes Info.plist again in the build after a clean one, and so
    # signs, whatever the phase does.
    assert_unsigned_again(project)

    change_program(project)
    File.write(stop, "")
    build(project, succeeds: false)
    File.delete(stop)
    assert_signed build(project)

    app = build(write_project(gem: false))
    assert_signed app
    assert_empty Dir.glob("fledgeext.*", base: File.join(app, "Frameworks"))
  end

  private def change_program(project)
    File.write(File.join(project, "fledge", "app", "main.rb"), "puts \"changed\"\n", mode: "a")
  end

  # Has the build phase of +project+ fail, once all its work is done, while
  # the file at the path returned is there.
  private def stoppable(project)
    File.write(File.join(project, "fledge-frameworks.sh"), "test ! -e \"$PROJECT_DIR/stop\"\n", mode: "a")
    File.join(project, "stop")
  end

  private def assert_unsigned_again(project)
    seal = File.join(build(project), "_CodeSignature", "CodeResources")
    signed = File.mtime(seal)
    assert_equal signed, File.mtime(File.join(build(project), "_CodeSignature", "CodeResources"))
  end

  # The app's Xcode project, written in place of the last one, with the
  # gem tabled when +gem+.
  private def write_project(gem:)
    root = File.join(@dir, "apps", NAME)
    FileUtils.rm_rf(root)
    write(root, "fledge.kdl", "name #{NAME.inspect}\nidentifier \"com.setdef.fledge.#{NAME}\"\n")
    write(root, "main.rb", gem ? "require \"tabled\"\nputs Tabled\n" : "puts 1\n")
    write_gem(root) if gem
    app = MobileParity::App.new(path: root, name: NAME, identifier: "com.setdef.fledge.#{NAME}", prints: /./)
    MobileParity.projects("ios", runtimes:, out: File.join(@dir, "dist"), apps: [app]).fetch(app)
  end

  private def write_gem(root)
    GEM.each { |path, text| write(root, "tabled/#{path}", text) }
    write(root, "tabled/tabled.gemspec", <<~RUBY)
      Gem::Specification.new do |spec|
        spec.name = "tabled"
        spec.version = "1.0.0"
        spec.authors = ["Kerrick Long"]
        spec.summary = "A gem with an extension"
        spec.files = #{GEM.keys.inspect}
        spec.extensions = ["ext/tabled/extconf.rb"]
      end
    RUBY
    write(root, "Gemfile", "source \"https://rubygems.org\"\n\ngem \"tabled\", path: \"tabled\"\n")
    write(root, "Gemfile.lock", <<~LOCK)
      PATH
        remote: tabled
        specs:
          tabled (1.0.0)

      GEM
        remote: https://rubygems.org/
        specs:

      PLATFORMS
        ruby

      DEPENDENCIES
        tabled!
    LOCK
  end

  private def write(root, path, text)
    FileUtils.mkdir_p(File.dirname(File.join(root, path)))
    File.write(File.join(root, path), text)
  end

  # Builds +project+ in the same folders each time, as a developer's Xcode
  # does, and returns the app.
  private def build(project, succeeds: true)
    derived = File.join(@dir, "derived")
    out, status = Open3.capture2e("xcodebuild", "-project", File.join(project, "#{NAME}.xcodeproj"), "-scheme", NAME,
      "-configuration", "Debug", "-destination", "generic/platform=iOS Simulator", "-derivedDataPath", derived, "build")
    assert_equal succeeds, status.success?, out.lines.last(60).join
    File.join(derived, "Build", "Products", "Debug-iphonesimulator", "#{NAME}.app")
  end

  private def assert_signed(app)
    out, status = Open3.capture2e("codesign", "--verify", "--deep", "--strict", app)
    assert_predicate status, :success?, out
  end

  # The folder of the runtimes, which holds iOS's, as rake runtime writes
  # them.
  private def runtimes
    dir = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../../tmp/runtime", __dir__))
    file = File.join(dir, Fledge::Runtimes.file_name(Fledge::MobilePlatform.find("ios")))
    ios_missing("no #{File.basename(file)} in #{dir}; run bundle exec rake runtime[ios]") unless File.file?(file)
    dir
  end
end
