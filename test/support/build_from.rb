# frozen_string_literal: true

require "stringio"
require_relative "copies_asked"

# What the tests of fledge build --from APP share:
# test/build_from_test.rb's, with fake runtimes alone, and
# test/integration/build_from_tools_test.rb's, with the tools of the
# platform the app is for. Each test has a folder of its own, with a fake
# runtime for every platform.
module BuildFromHelpers
  include CopiesAsked

  LINUX = "x86_64-linux"

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @runtimes = File.join(@dir, "runtimes")
    FileUtils.mkdir_p(@runtimes)
    Fledge::Platform.names.each { |name| FakeRuntime.write(@runtimes, Fledge::Platform.find(name)) }
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # The absolute path of +path+, as a build run in @dir prints it.
  def absolute(path)
    Dir.chdir(@dir) { File.expand_path(path) }
  end

  def build(*argv, host: LINUX, env: { "FLEDGE_RUNTIME_DIR" => @runtimes }, sums: FakeRuntime.sums(env.fetch("FLEDGE_RUNTIME_DIR", @runtimes)),
    fledge: Fledge::Assembly::FledgeTool.new
  )
    out = StringIO.new
    err = StringIO.new
    command = Fledge::CLI::Build.new(out:, err:, env: cached_here(env), host: Gem::Platform.new(host), sums:,
      gemspec_loads: NO_GEMSPEC_LOADS, fledge:)
    status = Dir.chdir(@dir) { command.call(argv) }
    [out.string, err.string, status]
  end

  # +env+ with a cache of this test's own, unless it says one, so that the
  # runtimes a build joins are no other test's, and none of the computer's.
  def cached_here(env)
    { "XDG_CACHE_HOME" => File.join(@dir, "cache") }.merge(env)
  end

  # A gem in +folder+ whose lib/NAME.rb defines +body+.
  def path_gem(folder, name)
    FileUtils.mkdir_p(File.join(folder, "lib"))
    File.write(File.join(folder, "#{name}.gemspec"),
      "Gem::Specification.new { |s| s.name = #{name.inspect}; s.version = '1.0'; s.summary = 'x'; s.authors = ['x']; " \
        "s.files = ['lib/#{name}.rb'] }\n")
    File.write(File.join(folder, "lib", "#{name}.rb"), "# #{name}\n")
  end

  # The project of the app others are built from: Player, whose Gemfile
  # takes greeter from a folder inside it and elsewhere from one beside
  # it, and whose fledge.kdl adds +config+, which may give it another name.
  def player(config = "")
    root = FakeApp.write(@dir, "player")
    path_gem(File.join(root, "vendor", "greeter"), "greeter")
    path_gem(File.join(@dir, "elsewhere"), "elsewhere")
    File.write(File.join(root, "Gemfile"), "source \"https://rubygems.org\"\n\ngem \"greeter\", path: \"vendor/greeter\"\ngem \"elsewhere\", path: \"../elsewhere\"\n")
    File.write(File.join(root, "Gemfile.lock"), <<~LOCK)
      PATH
        remote: ../elsewhere
        specs:
          elsewhere (1.0)

      PATH
        remote: vendor/greeter
        specs:
          greeter (1.0)

      GEM
        remote: https://rubygems.org/
        specs:

      PLATFORMS
      #{Fledge::Platform.names.sort.map { |platform| "  #{platform}" }.join("\n")}

      DEPENDENCIES
        elsewhere!
        greeter!

      CHECKSUMS
        elsewhere (1.0)
        greeter (1.0)

      BUNDLED WITH
        #{Bundler::VERSION}
    LOCK
    File.write(File.join(root, "fledge.kdl"), "#{'name Player' unless config.match?(/^name /)}\nversion \"9.9\"\npublisher \"Player Inc.\"\n#{config}")
    root
  end

  # A project with no gems of its own, which fledge.kdl names Game.
  def game(config = "")
    root = FakeApp.write(@dir, "game")
    File.write(File.join(root, "main.rb"), "require \"greeter\"\nputs 'game'\n")
    FileUtils.mkdir_p(File.join(root, "assets"))
    File.write(File.join(root, "assets", "level.txt"), "1\n")
    File.write(File.join(root, "fledge.kdl"), "name Game\n#{config}")
    root
  end

  # Builds Player for +host+, which says +says+ on standard error, and
  # returns its folder.
  def built_player(config = "", host: LINUX, says: "", **)
    player(config)
    _, err, status = build("-o", "players", "player", host:, **)
    assert_equal [0, says], [status, err]
    File.join(@dir, "players", "Player-#{Fledge::Platform.local(Gem::Platform.new(host))}")
  end

  def files(folder)
    Dir.glob("**/*", File::FNM_DOTMATCH, base: folder).reject { |path| File.basename(path) == "." }.sort
  end

  # The value of the block, which runs as Fledge does when nothing has
  # given Bundler a Gemfile: BUNDLE_GEMFILE is unset, and Bundler looks
  # for one from the top of the disk, since the folder the tests' own
  # folders are made in may be below a project.
  def without_a_gemfile
    saved = ENV.delete("BUNDLE_GEMFILE")
    pwd = Bundler::SharedHelpers.method(:pwd)
    Bundler::SharedHelpers.define_singleton_method(:pwd) { File.expand_path("/") }
    Bundler.reset_settings_and_root!
    assert_raises(Bundler::GemfileNotFound) { Bundler.root }
    yield
  ensure
    Bundler::SharedHelpers.define_singleton_method(:pwd, pwd)
    ENV["BUNDLE_GEMFILE"] = saved
    Bundler.reset_settings_and_root!
  end

  # A folder of no runtimes, so that none is at hand.
  def no_runtime
    folder = File.join(@dir, "no runtimes")
    FileUtils.mkdir_p(folder)
    { "FLEDGE_RUNTIME_DIR" => folder }
  end
end
