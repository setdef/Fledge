# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../../tasks/chosen_ruby"
require "fledge/chosen_ruby"
require "json"
require "open3"

# An app of this computer's platform on the ruby of a release of Outfit's
# that its project chose (issue 659), built on the runtimes in
# FLEDGE_RUNTIME_DIR or tmp/runtime. The release is another one than the
# kits there were tested with (tasks/chosen_ruby.rb, which put its archives
# beside them), so each kit is fitted to a ruby that is not its own.
class ChosenRubyIntegrationTest < Minitest::Test
  # What a program can tell of the Ruby it runs on, and of the Ruby that a
  # program it starts does.
  MAIN = <<~'RUBY'
    require "json"
    require "openssl"
    require "rbconfig"
    child = IO.popen([RbConfig.ruby, "-e", "print RUBY_DESCRIPTION[/\\A\\S+ \\S+/]"], &:read)
    puts JSON.generate(ruby: RUBY_DESCRIPTION[/\A\S+ \S+/], child:, gems: Gem.path, prefix: RbConfig::CONFIG["prefix"],
      digest: OpenSSL::Digest::SHA256.hexdigest("fledge")[0, 8])
    exit 7
  RUBY

  def setup
    @platform = Fledge::Platform.local
    @runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../../tmp/runtime", __dir__))
    @dir = File.realpath(Dir.mktmpdir("chosen-ruby"))
    ChosenRubies.write_sums(File.join(@dir, "home"))
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # The chosen ruby's archive for this platform's kit, by its name. Skips
  # the test when this computer lacks either, unless FLEDGE_REQUIRE_RUNTIME
  # is set, as CI sets it, which fails it, or when the release pinned for
  # this has no such ruby.
  def archive(opt_in:)
    kit = File.join(@runtimes, Fledge::Runtimes.kit_name(@platform, opt_in:))
    lacking("no #{File.basename(kit)} in #{@runtimes}; run bundle exec rake runtime") unless File.file?(kit)
    name = ChosenRubies.beside(Fledge::RuntimeJoin::Kit.read(kit).name) or
      skip "#{ChosenRubies::PINS} pins no #{'opt-in ' if opt_in}ruby for #{@platform}"
    there = File.join(ChosenRubies.choice.folder, name)
    lacking("no #{there} in #{@runtimes}; run bundle exec ruby tasks/chosen_ruby.rb #{@runtimes}") unless File.file?(File.join(@runtimes, there))
    name
  end

  def lacking(message)
    ENV["FLEDGE_REQUIRE_RUNTIME"] ? flunk(message) : skip(message)
  end

  # The version of Ruby in the archive +name+, as RUBY_DESCRIPTION gives it.
  def version(name)
    name[/\Aruby-(\d+\.\d+\.\d+(?:-\w+)?)\./, 1].delete("-")
  end

  def test_an_app_runs_on_the_default_ruby_of_the_release_its_project_chose
    assert_runs_on(archive(opt_in: false), opt_in: false)
  end

  def test_an_app_runs_on_the_opt_in_ruby_of_the_release_its_project_chose
    assert_runs_on(archive(opt_in: true), opt_in: true)
  end

  private def assert_runs_on(name, opt_in:)
    chosen = Fledge::ChosenRuby.new(ChosenRubies.choice)
    runtimes = Fledge::Runtimes.new(folder: @runtimes, unchecked: true, cache_home: File.join(@dir, "home"), opt_in:, chosen:)
    root = lay_out(runtimes.archive(@platform))

    # Without what this test's Ruby and Bundler set for the programs they
    # start, and with a gem folder of the person's, which no app reads.
    env = ENV.to_h.reject { |variable, _| variable.match?(/\A(?:RUBY|GEM_|BUNDLE_|BUNDLER_)/i) }.merge("GEM_HOME" => @dir)
    out, err, status = Open3.capture3(env, File.join(root, @platform.executable("launcher")), unsetenv_others: true)

    assert_equal [7, ""], [status.exitstatus, err]
    said = JSON.parse(out)
    ruby = "ruby #{version(name)}"

    assert_equal [ruby, ruby, OpenSSL::Digest::SHA256.hexdigest("fledge")[0, 8]], said.values_at("ruby", "child", "digest")
    assert_equal [File.join(said.fetch("prefix"), "lib/ruby/gems", said.fetch("gems").first.split("/").last)], said.fetch("gems"), "only the app's gems"
    assert_includes File.read(File.join(root, "notices", "NOTICES.txt")), "#{ChosenRubies.choice.url}/#{name.delete_suffix('.tar.gz')}.notices.txt"
  end

  # The app of MAIN on the runtime in +archive+, as fledge build lays one
  # out, and its folder.
  private def lay_out(archive)
    Fledge::Archive.unpack(archive, into: @dir)
    root = File.join(@dir, File.basename(archive).sub("-#{Fledge::VERSION}", "").delete_suffix(".tar.gz"))
    FileUtils.mkdir_p(File.join(root, "app"))
    File.write(File.join(root, "app", "main.rb"), MAIN)
    File.write(File.join(root, "fledge.cfg"), "entry = main.rb\n")
    root
  end
end
