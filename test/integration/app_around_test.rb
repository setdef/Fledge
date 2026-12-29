# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/fledge_folder"
require_relative "../support/gems"
require_relative "../support/git_repos"
require "open3"

# An app that Fledge is in (build-tools), whose gems this computer compiles,
# and a game that the Fledge in it builds by an ordinary build: with its
# compiled gems, on the app's Ruby, with no Ruby of the developer's in reach,
# and with neither the gem server, nor git's repository, nor a gem that
# compiles again. Then the game runs. test/app_around_test.rb covers the rest
# with fake runtimes.
#
# It needs a compiler, and the runtime as test/integration/native_build_test.rb
# finds it.
class AppAroundIntegrationTest < Minitest::Test
  # A gem that compiles only where the test has it, and says so when a build
  # tries to compile it anywhere else.
  def self.files(name)
    {
      "ext/#{name}/extconf.rb" => "abort 'compiled again' unless ENV['FLEDGE_TEST_COMPILES']\nrequire 'mkmf'\ncreate_makefile('#{name}/#{name}')\n",
      "ext/#{name}/#{name}.c" => <<~C,
        #include <ruby.h>

        static VALUE greet(VALUE self) { return rb_str_new_cstr("hello from #{name}"); }

        void Init_#{name}(void) { rb_define_singleton_method(rb_define_module("#{name.capitalize}"), "greet", greet, 0); }
      C
      "lib/#{name}.rb" => "require '#{name}/#{name}'\n",
    }
  end

  PROGRAM = "require 'served'\nrequire 'cloned'\nputs Served.greet, Cloned.greet\n"

  def setup
    @platform = Fledge::Platform.local
    @runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.expand_path("../../tmp/runtime", __dir__))
    name = Fledge::Runtimes.file_name(@platform)
    need("no #{name} in #{@runtimes}; run bundle exec rake runtime") unless File.file?(File.join(@runtimes, name))
    @dir = File.realpath(Dir.mktmpdir)
    @served = FakeGem.build(@dir, "served", files: self.class.files("served"), extensions: ["ext/served/extconf.rb"])
    @repo, @revision = FakeRepo.write(@dir, "cloned-gems", gems: { "cloned" => self.class.files("cloned") }, extensions: { "cloned" => ["ext/cloned/extconf.rb"] })
  rescue Fledge::Error => e
    need(e.message)
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
  end

  def need(message)
    flunk message if ENV["FLEDGE_REQUIRE_RUNTIME"]
    skip message
  end

  # A project called +name+ that locks both gems, whose fledge.kdl is
  # +config+. Its gemspec runs no git, which a person's computer may lack.
  def project(name, config)
    root = FakeProject.write(@dir, name:, dependencies: { "served" => ">= 0" }, locked: [@served], remote: "https://gems.fledge.invalid/",
      bundled_with: FakeProject.runtime_bundler, gemfile: "gem 'cloned', git: #{@repo.inspect}, branch: 'trunk', glob: 'gems/*/*.gemspec'\n", lock_dependencies: ["cloned!"])
    lock = File.join(root, "Gemfile.lock")
    File.write(lock, "GIT\n  remote: #{@repo}\n  revision: #{@revision}\n  branch: trunk\n  glob: gems/*/*.gemspec\n  specs:\n    cloned (1.0)\n\n" \
      "#{File.read(lock).sub("CHECKSUMS\n", "CHECKSUMS\n  cloned (1.0)\n")}")
    gemspec = File.join(root, "#{name}.gemspec")
    File.write(gemspec, File.read(gemspec).sub(/spec\.files = .*/, "spec.files = []"))
    File.write(File.join(root, "exe", name), PROGRAM)
    File.write(File.join(root, "fledge.kdl"), "name \"#{name.capitalize}\"\n#{config}")
    root
  end

  # The folder that holds the app folder of the app Engine, built with
  # +options+, whose fledge.kdl has +config+.
  def engine(config, *options)
    root = project("engine", "build-tools #true\n#{config}")
    FileUtils.mkdir_p(File.join(root, "vendor/cache"))
    FileUtils.cp(@served.path, File.join(root, "vendor/cache"))
    status, err = FledgeFolder.build(@dir, *options, "--out", File.join(@dir, "engines"), root, env: runtimes.merge("FLEDGE_TEST_COMPILES" => "1"))
    assert_equal 0, status, err
    File.dirname(Dir.glob(File.join(@dir, "engines/Engine-#{@platform}/{,Engine.app/Contents/Resources/}fledge.cfg")).first)
  end

  def runtimes
    { "FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1", "XDG_CACHE_HOME" => File.join(@dir, "cache") }
  end

  # The environment of a person's computer: on Windows, whose PATH leads to
  # Windows alone.
  def bare
    temporary = ENV.slice("TMPDIR", "TEMP", "TMP")
    return temporary.merge("PATH" => "/usr/bin:/bin") unless @platform.windows?

    temporary.merge("SystemRoot" => ENV.fetch("SystemRoot"), "PATH" => File.join(ENV.fetch("SystemRoot"), "System32"))
  end

  # Takes the developer's gems and repository away, has the Fledge in the app
  # at +folder+ build the game, and gives what the game prints.
  def played(folder, *options)
    game = project("game", "")
    FileUtils.rm_rf([@repo, @served.path, File.join(@dir, "engine"), File.join(@dir, "cache/fledge/git"), File.join(@dir, "cache/fledge/gems")])

    fledge = File.join(folder, "tools", "fledge", @platform.executable("fledge"))
    _, err, status = Open3.capture3(bare.merge(runtimes), fledge, "build", *options, "--out", File.join(@dir, "games"), game, unsetenv_others: true)

    assert_equal 0, status.exitstatus, err
    assert_includes err.delete("\r"), "Using cloned 1.0, served 1.0.0 from Engine, compiled earlier\n"
    refute_match(/^(?:Compiling|Fetching|Downloading)/, err)
    out, status = Open3.capture2e(bare, File.join(@dir, "games/Game-#{@platform}", @platform.executable("Game")), unsetenv_others: true)
    assert_equal 0, status.exitstatus, out
    out.delete("\r")
  end

  # On a Mac, the app is a bundle that a build signs, which changes the files
  # after Fledge noted where they are, and seals what it noted.
  def test_the_fledge_in_an_app_builds_another_with_its_compiled_gems
    mac = @platform.os == "darwin"
    signing = mac ? ["--sign", "-"] : []
    folder = engine(mac ? "kind windowed\nidentifier \"com.example.Engine\"\ninstallers\n" : "", *signing)

    assert_equal "hello from served\nhello from cloned\n", played(folder, *signing)
    return unless mac

    out, status = Open3.capture2e("codesign", "--verify", "--strict", "--deep", folder.delete_suffix("/Contents/Resources"))
    assert_predicate status, :success?, out
  end
end
