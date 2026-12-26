# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/chosen_ruby_project"
require "json"
require "open3"
require "stringio"

# fledge build for this computer's platform, of a project that chose a
# release of Outfit's that its Fledge's kits were not tested with (issue
# 659), with the runtimes in FLEDGE_RUNTIME_DIR or tmp/runtime, beside which
# tasks/chosen_rubies.rb put the release's archives. Each kit is fitted to a
# ruby that is not its own: one whose files are laid out as its own ruby's
# are, and one whose aren't. The app has a console and a windowed program,
# and a gem with a C++ extension, which compiles for the chosen ruby.
class ChosenRubiesTest < Minitest::Test
  include ChosenRubyProject

  # What a program can tell of the Ruby it runs on, and of the Ruby that a
  # program it starts does. A windowed program on Windows has no standard
  # output, so each writes it to a file.
  MAIN = <<~'RUBY'
    require "census"
    require "json"
    require "openssl"
    require "rbconfig"
    child = IO.popen([RbConfig.ruby, "-e", "print RUBY_DESCRIPTION[/\\A\\S+ \\S+/]"], &:read)
    File.write(ARGV.fetch(0), JSON.generate(ruby: RUBY_DESCRIPTION[/\A\S+ \S+/], child:, gems: Gem.path, prefix: RbConfig::CONFIG["prefix"],
      digest: OpenSSL::Digest::SHA256.hexdigest("fledge")[0, 8], count: Census.count_of("the cat saw the hat", "the")))
    exit 7
  RUBY

  def setup
    @platform = Fledge::Platform.local
    @runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../../tmp/runtime", __dir__))
    @dir = Fledge::LongPath.of(File.realpath(Dir.mktmpdir("chosen-ruby")))
    @home = File.join(@dir, "home")
    ChosenRubies.write_sums(@home)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Skips the test, unless FLEDGE_REQUIRE_RUNTIME is set, as CI sets it,
  # which fails it.
  def lacking(message)
    ENV["FLEDGE_REQUIRE_RUNTIME"] ? flunk(message) : skip(message)
  end

  def test_an_app_runs_on_a_ruby_laid_out_as_the_tested_one
    assert_runs_on("laid-out-alike")
  end

  def test_an_app_runs_on_a_ruby_laid_out_otherwise_than_the_tested_one
    assert_runs_on("laid-out-otherwise")
  end

  def test_an_app_runs_on_a_chosen_opt_in_ruby
    assert_runs_on("laid-out-otherwise", opt_in: true)
  end

  private def assert_runs_on(pin, opt_in: false)
    release = release(pin)
    name = archive(release, @platform, @runtimes, opt_in:)
    app = built(project(release.choice, opt_in:), release.choice)

    %w[Console Windowed].each do |program|
      said = said_by(program, app)

      assert_equal ["ruby #{version(name)}"] * 2, said.values_at("ruby", "child"), program
      assert_equal [OpenSSL::Digest::SHA256.hexdigest("fledge")[0, 8], 2], said.values_at("digest", "count"), program
      assert_empty said.fetch("gems").reject { |path| path.start_with?(said.fetch("prefix"), File.realpath(app)) }, "only the app's gems"
    end
    notices = Dir.glob("**/notices/NOTICES.txt", base: app).first

    assert_includes File.read(File.join(app, notices)), "#{release.choice.url}/#{name.delete_suffix('.tar.gz')}.notices.txt"
  end

  # A project of a console and a windowed program, which chose +choice+.
  private def project(choice, opt_in:)
    write_project(File.join(@dir, "chosen"), choice, opt_in:, files: { "main.rb" => MAIN, "window.rb" => MAIN }, config: <<~KDL)
      name "Chosen"
      installers
      program "main.rb" name="Console"
      program "window.rb" name="Windowed" kind=windowed identifier="com.setdef.fledge.Chosen"
    KDL
  end

  # The folder that fledge build writes of the project at +root+.
  private def built(root, choice)
    out = StringIO.new
    err = StringIO.new
    env = ENV.to_h.merge("FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1", "XDG_CACHE_HOME" => @home)
    status = Fledge::CLI::Build.new(out:, err:, env:).call(["-o", File.join(@dir, "dist"), root])

    assert_equal 0, status, err.string
    assert_includes err.string, "Building on #{choice}, Ruby "
    File.join(@dir, "dist", "Chosen-#{@platform}")
  end

  # What the +program+ of the +app+ says, run without what this test's Ruby
  # and Bundler set for the programs they start, and with a gem folder of
  # the person's, which no app reads.
  private def said_by(program, app)
    file = File.join(@dir, "#{program}.json")
    path = Dir.glob("**/#{@platform.executable(program)}", base: app).find { |found| File.file?(File.join(app, found)) }
    env = ENV.to_h.reject { |variable, _| variable.match?(/\A(?:RUBY|GEM_|BUNDLE_|BUNDLER_)/i) }.merge("GEM_HOME" => @dir)
    out, status = Open3.capture2e(env, File.join(app, path), file, unsetenv_others: true)

    assert_equal [7, ""], [status.exitstatus, out], program
    JSON.parse(File.read(file))
  end
end
