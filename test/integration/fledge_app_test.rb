# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/binaries"
require_relative "../support/gem_server"
require_relative "../support/gems"
require_relative "../support/shared_builds"
require_relative "../../tasks/computer_folders"
require_relative "../../tasks/fledge_app"
require_relative "../../tasks/winget_folder"
require "digest"
require "open3"
require "stringio"

# Fledge built as a Fledge app from this checkout (tasks/fledge_app.rb),
# on the runtime the other integration tests build on, and that app's
# fledge building examples/hello on a computer whose PATH leads to no
# Ruby, Bundler, or compiler. The gem that the build writes beside the
# archive is installed with this Ruby's gem, as a developer installs it
# from RubyGems.org.
#
# It needs the runtime, as test/integration/native_build_test.rb finds it,
# and a compiler for the gems of Fledge's Gemfile.lock that compile. Without a
# runtime it skips, unless FLEDGE_REQUIRE_RUNTIME is set, as CI sets it.
#
# It asks no server (issue 614), so it needs bundle install, and the crates
# of the Rust gems: run bundle exec ruby tasks/app_downloads.rb first.
class FledgeAppBuildTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  # A proxy nothing listens on, so that a command that asks a server fails
  # though the server answers.
  REFUSED = "http://127.0.0.1:9"
  OFFLINE = { "http_proxy" => REFUSED, "https_proxy" => REFUSED, "no_proxy" => "" }.freeze

  def setup
    @platform = Fledge::Platform.local
    @runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.join(ROOT, "tmp", "runtime"))
    name = Fledge::Runtimes.file_name(@platform)
    need("no #{name} in #{@runtimes}; run bundle exec rake runtime") unless File.file?(File.join(@runtimes, name))
  rescue Fledge::Error => e
    need(e.message)
  end

  def need(message)
    flunk message if ENV["FLEDGE_REQUIRE_RUNTIME"]
    skip message
  end

  def test_the_apps_fledge_prints_its_version_with_no_ruby_in_reach
    out, status = Open3.capture2e(bare, fledge, "--version", unsetenv_others: true)

    assert_equal [0, "fledge #{Fledge::VERSION}\n"], [status.exitstatus, out]
  end

  def test_the_apps_fledge_builds_an_app_that_runs_with_no_ruby_in_reach
    Dir.mktmpdir do |dir|
      project = File.join(dir, "hello")
      FileUtils.cp_r(File.join(ROOT, "examples", "hello"), project)
      env = bare.merge("FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1", "XDG_CACHE_HOME" => File.join(dir, "cache"))

      out, err, status = Open3.capture3(env, fledge, "build", "--out", File.join(dir, "dist"), project, unsetenv_others: true)
      assert_equal 0, status.exitstatus, err
      assert_equal "#{File.join(dir, 'dist', "Hello-#{@platform}#{@platform.archive_extension}")}\n", out.lines.first

      hello, ran = Open3.capture2e(bare, File.join(dir, "dist", "Hello-#{@platform}", @platform.executable("Hello")), unsetenv_others: true)
      assert_equal 0, ran.exitstatus, hello
      assert_match(/\AHello from Ruby 4\.1\.\d+ on /, hello)
    end
  end

  # WinGet can't upgrade or uninstall an app with a path too long for its
  # folder (issue 684). The app's gems have the same paths on every platform,
  # below a folder that Windows' runtime has and the others don't, and ARM64's
  # archive has the longest name.
  def test_the_apps_paths_leave_room_for_wingets_folder
    paths = files(built).map { |path| "fledge-aarch64-mingw-ucrt/#{@platform.windows? ? path : path.sub(%r{\Alib/ruby/}, 'ruby/lib/ruby/')}" }

    assert_empty WingetFolder.too_long(paths)
  end

  # Cargo keeps notes of the compiler, with its folders, in what it builds,
  # and Bundler a folder of what it installed. A compiled file can have such
  # a path in it, as it has in any app that fledge build compiles a gem for.
  # A file that the build copied from the checkout or from a gem has what it
  # had there, such as the /tmp of an example, which the build didn't write.
  def test_no_file_that_the_build_adds_but_a_compiled_one_has_the_path_of_a_folder_of_this_computer
    folders = ComputerFolders.new([Dir.home, ROOT, Dir.tmpdir, Gem.dir])
    ours = files(built).select { |path| path.start_with?("app/") || path == "fledge.cfg" }.reject { |path| path.match?(/\.(?:so|bundle)\z/) }
    copied = digests_of_what_the_build_copies

    assert_empty(ours.select { |path| File.binread(File.join(built, path)).then { |content| folders.in?(content) && !copied.include?(Digest::SHA256.digest(content)) } })
  end

  # Each license and notice of the gems that the app takes from folders, and
  # of the crates' source in them, beside NOTICES.txt, which lists what their
  # extensions contain.
  def test_the_app_has_the_licenses_that_its_gems_from_folders_come_with
    gems = Bundler.definition.specs_for([:default]).select { |gem| GemsByPath::FOLDERS.key?(gem.name) }
    gems.each do |gem|
      texts = GemsByPath.files(gem).select { |path| path.split("/").any? { |part| part.match?(ExtensionNotices::TEXTS) } }

      refute_empty texts, gem.name
      texts.each { |path| assert_equal File.binread(File.join(gem.full_gem_path, path)), File.binread(File.join(built, "app", "vendor", "cache", GemsByPath::FOLDERS.fetch(gem.name), path)) }
    end
  end

  # A developer with no Ruby installs and locks a project's gems with the
  # app's Bundler, builds, and leaves the app as it was.
  def test_the_apps_fledge_bundle_locks_gems_and_changes_nothing_in_the_app
    Dir.mktmpdir do |dir|
      project = glossary_project(dir)
      # RubyGems finds its system's gemrc by SystemDrive, which every Windows sets.
      env = bare.merge(ENV.slice("SystemDrive"), "FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1",
        "XDG_CACHE_HOME" => File.join(dir, "cache"), "HOME" => dir, "USERPROFILE" => dir)
      before = contents(built)

      [%w[bundle install --local], %w[build --out dist]].each do |words|
        out, status = Open3.capture2e(env, fledge, *words, chdir: project, unsetenv_others: true)

        assert_equal 0, status.exitstatus, out
      end
      said, status = Open3.capture2e(env, fledge, "bundle", "exec", "ruby", "-e", "require 'glossary'; exit 3", chdir: project,
        unsetenv_others: true)

      assert_equal 3, status.exitstatus, said
      refute_empty Dir.glob("fledge/bundle/*/gems/glossary-1.0.0", base: File.join(dir, "cache"))
      assert_equal before, contents(built)
    end
  end

  def test_gem_install_gives_the_fledge_command_of_the_app_the_archive_holds
    Dir.mktmpdir do |dir|
      home = install_the_gem(dir)

      out, status = developers(home, Gem.ruby, File.join(home, "bin", "fledge"), "--version")

      assert_equal [0, "fledge #{Fledge::VERSION}\n"], [status.exitstatus, out.delete("\r")]
      assert_equal tree(built), tree(File.join(home, "gems", File.basename(the_gem, ".gem"), "libexec"))
      assert_empty Gem::Package.new(the_gem).spec.dependencies

      out, status = developers(home, Gem.ruby, "-S", "gem", "uninstall", "--all", "--executables", "fledge")

      assert_equal 0, status.exitstatus, out
      assert_empty Dir.glob("**/fledge*", base: home)
    end
  end

  # The line gem "fledge" in a group that doesn't ship gives bundle exec
  # fledge to the project that fledge is building.
  def test_a_project_that_locks_the_gem_builds_with_bundle_exec_and_ships_nothing_of_fledge
    Dir.mktmpdir do |dir|
      home = install_the_gem(dir)
      project = locked_project(home, File.join(dir, "greet"), %(group :development do\n  gem "fledge"\nend\n))
      env = { "FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1", "XDG_CACHE_HOME" => File.join(dir, "cache") }

      out, status = developers(home, Gem.ruby, "-S", "bundle", "exec", "fledge", "build", "--out", "dist", env:, chdir: project)
      assert_equal 0, status.exitstatus, out

      app = File.join(project, "dist", "Greet-#{@platform}")
      assert_empty Dir.glob("**/{fledge-[0-9]*,lib/fledge.rb}", base: app)
      said, ran = Open3.capture2e(bare, File.join(app, @platform.executable("Greet")), unsetenv_others: true)
      assert_equal [0, "hello\n"], [ran.exitstatus, said.delete("\r")]
    end
  end

  # An app gets what gem install gives, so one whose gem depends on Fledge's
  # gem gets that gem, whose fledge runs on the app's Ruby.
  def test_an_app_whose_gem_depends_on_fledge_builds_and_holds_its_fledge
    Dir.mktmpdir do |dir|
      home = install_the_gem(dir)
      framework = FakeGem.build(dir, "framework", dependencies: { "fledge" => ">= 0" })
      out, status = developers(home, Gem.ruby, "-S", "gem", "install", "--local", "--no-document", framework.path)
      assert_equal 0, status.exitstatus, out
      project = locked_project(home, File.join(dir, "greet"), %(gem "framework"\n),
        program: %(exit system(Gem.ruby, Gem.loaded_specs.fetch("fledge").bin_file("fledge"), "--version")\n))
      add_the_checksum(File.join(project, "Gemfile.lock"), framework.path)
      FileUtils.mkdir_p(File.join(project, "vendor", "cache"))
      FileUtils.cp([the_gem, framework.path], File.join(project, "vendor", "cache"))
      env = { "FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1", "XDG_CACHE_HOME" => File.join(dir, "cache") }

      out, status = developers(home, Gem.ruby, "-S", "bundle", "exec", "fledge", "build", "--out", "dist", env:, chdir: project)
      assert_equal 0, status.exitstatus, out

      app = File.join(project, "dist", "Greet-#{@platform}")
      held = Dir.glob("**/gems/#{File.basename(the_gem, '.gem')}", base: app)
      assert_equal 1, held.size, held.inspect
      assert_equal tree(built).map(&:first), tree(File.join(app, held.first, "libexec")).map(&:first)
      said, ran = Open3.capture2e(bare, File.join(app, @platform.executable("Greet")), unsetenv_others: true)
      assert_equal [0, "fledge #{Fledge::VERSION}\n"], [ran.exitstatus, said.delete("\r")]
    end
  end

  # bundle exec gives fledge the bundle it is in, whose files are neither
  # the project's nor Fledge's own.
  def test_under_bundle_exec_what_fledge_says_of_a_lockfile_gives_the_path_of_the_projects_it_builds
    Dir.mktmpdir do |dir|
      dir = File.realpath(dir)
      home = install_the_gem(dir)
      tools = locked_project(home, File.join(dir, "tools"), "gem \"fledge\"\n")
      project = File.join(dir, "greet")
      FileUtils.mkdir_p(project)
      { "Gemfile" => "gem \"glossary\"\n", "Gemfile.lock" => "PLATFORMS\n  ruby\n\nDEPENDENCIES\n", "main.rb" => "" }
        .each { |name, text| File.write(File.join(project, name), text) }

      out, status = developers(home, Gem.ruby, "-S", "bundle", "exec", "fledge", "build", project, chdir: tools)

      assert_equal 1, status.exitstatus, out
      assert_includes out, "Bundler can't read #{File.join(project, 'Gemfile')} and #{File.join(project, 'Gemfile.lock')}:"
      assert_includes out, "add the updated ../greet/Gemfile.lock to version control"
    end
  end

  # The gem fledge build wrote beside the app's archive.
  private def the_gem = File.join(File.dirname(built), FledgeApp.gem_file(@platform))

  # A folder in +dir+ that is a developer's gem home with the gem
  # installed in it.
  private def install_the_gem(dir)
    home = File.join(dir, "gems")
    out, status = developers(home, Gem.ruby, "-S", "gem", "install", "--local", "--no-document", the_gem)
    assert_equal 0, status.exitstatus, out
    home
  end

  # A project at +root+ whose Gemfile holds +lines+, locked from the gems
  # installed in +home+, so that no command needs the network.
  private def locked_project(home, root, lines, program: "puts \"hello\"\n")
    FileUtils.mkdir_p(root)
    File.write(File.join(root, "Gemfile"), "source \"https://gems.fledge.invalid\"\n#{lines}")
    File.write(File.join(root, "main.rb"), program)
    out, status = developers(home, Gem.ruby, "-S", "bundle", "install", "--local", chdir: root)
    assert_equal 0, status.exitstatus, out
    add_the_checksum(File.join(root, "Gemfile.lock"), the_gem)
    root
  end

  # Bundler leaves a gem's checksum empty when no server listed it, and
  # RubyGems.org lists one, so this writes the one of the gem at +path+ into
  # +lockfile+ as a lock from RubyGems.org has it, where the lockfile locks
  # that gem.
  private def add_the_checksum(lockfile, path)
    name, version = File.basename(path, ".gem").split("-", 2)
    entry = "  #{name} (#{version})"
    File.write(lockfile, File.read(lockfile).sub(/^#{Regexp.escape(entry)}$/, "#{entry} sha256=#{Digest::SHA256.file(path).hexdigest}"))
  end

  # Runs +command+ as a developer with a Ruby does, whose gems go to
  # +home+, with nothing of this test's bundle.
  private def developers(home, *command, env: {}, **)
    Bundler.with_unbundled_env do
      path = [File.join(home, "bin"), ENV.fetch("PATH")].join(File::PATH_SEPARATOR)
      gems = { "GEM_HOME" => home, "GEM_PATH" => [home, Gem.default_dir].join(File::PATH_SEPARATOR), "PATH" => path, "BUNDLE_FROZEN" => nil }
      Open3.capture2e(OFFLINE.merge(gems, env), *command, **)
    end
  end

  # Each file and link of the folder +root+: a file's SHA-256 and whether
  # it runs, and a link's target.
  private def tree(root)
    Dir.glob("**/*", File::FNM_DOTMATCH, base: root).sort.filter_map do |path|
      file = File.join(root, path)
      next [path, File.readlink(file)] if File.symlink?(file)

      [path, Digest::SHA256.file(file).hexdigest, File.executable?(file)] if File.file?(file)
    end
  end

  # A project in +dir+ whose one gem is in its vendor/cache, so that no
  # command needs the network.
  private def glossary_project(dir)
    project = File.join(dir, "greet")
    FileUtils.mkdir_p(File.join(project, "vendor", "cache"))
    FileUtils.cp(File.join(ROOT, "test", "fixtures", "my_cool_app", "vendor", "cache", "glossary-1.0.0.gem"), File.join(project, "vendor", "cache"))
    File.write(File.join(project, "Gemfile"), "source \"https://gems.fledge.invalid\"\ngem \"glossary\"\n")
    File.write(File.join(project, "main.rb"), "require \"glossary\"\n")
    project
  end

  # The path of each file in the folder +root+.
  private def files(root)
    Dir.glob("**/*", File::FNM_DOTMATCH, base: root).sort.select { |path| File.file?(File.join(root, path)) }
  end

  # The SHA-256 of each file that the app's build can copy: those of the
  # checkout that it stages, and those of each other gem of the app's. The
  # folder of Fledge's gem is the whole checkout, with what was built in it.
  private def digests_of_what_the_build_copies
    gems = Bundler.definition.specs_for([:default]).reject { |gem| gem.name == "fledge" }
    copied = FledgeApp.files(ROOT).map { |path| File.join(ROOT, path) } +
      gems.flat_map { |gem| GemsByPath.files(gem).map { |path| File.join(gem.full_gem_path, path) } }
    copied.select { |path| File.file?(path) }.to_set { |path| Digest::SHA256.file(path).digest }
  end

  # Each file of the folder +root+, with its SHA-256.
  private def contents(root)
    files(root).map { |path| [path, Digest::SHA256.file(File.join(root, path)).hexdigest] }
  end

  # An app built with build-tools builds new apps with its gems, one of them
  # compiled for this platform and one with an extension, neither on a gem
  # server, with the Fledge in its tools folder, no compiler, and no network,
  # as examples/engine does. On a Mac, the app
  # is signed, so its file of the compiled gem isn't the published one. The person's
  # RUBYOPT names a file Ruby can't load, which would stop any Ruby that read
  # it.
  def test_an_app_with_build_tools_locks_its_own_gems_for_a_project_and_builds_it
    Dir.mktmpdir do |dir|
      game = game(dir, "require 'press'\nrequire 'kiln'\nputs Kiln::VERSION\n")
      before = contents(engine)

      out = play(dir, game, "RUBYOPT" => "-rno_such_file")

      assert_includes out, "Using kiln 1.0.0 from Engine, compiled earlier"
      assert_equal @platform.os == "darwin", out.include?("Using press-1.0.0-arm64-darwin.gem from Engine, whose developer signed the code in it")
      assert_equal sums_of_the_engines_gems, sums(game)
      assert_equal before, contents(engine)
      assert_equal "1.0.0\n", said_by_the_game(dir)
    end
  end

  # A game runs on the engine's Ruby, with the engine's gems, before anything was
  # locked or built for it.
  def test_an_app_with_build_tools_runs_a_project_from_its_folder
    Dir.mktmpdir do |dir|
      game = game(dir, "require 'press'\nrequire 'kiln'\nputs Kiln::VERSION\n")

      out, status = Open3.capture2e(bare, File.join(engine, @platform.executable("Play")), game, unsetenv_others: true)

      assert_equal [0, "1.0.0\n"], [status.exitstatus, out.delete("\r")]
      assert_equal %w[fledge.kdl main.rb], Dir.children(game).sort
    end
  end

  # A server has the engine's compiled gem as its author published it, and
  # lacks the engine's other. Then the server is gone.
  def test_a_person_adds_a_gem_to_a_project_that_an_app_builds
    Dir.mktmpdir do |dir|
      glaze = FakeGem.build(dir, "glaze", files: { "lib/glaze.rb" => "Glaze = 'glazed'\n" })
      server = GemServer.new([glaze.path, *Dir.glob(File.join(engines_gems, "press-*.gem"))])
      game = game(dir, "require 'press'\nrequire 'kiln'\nputs Kiln::VERSION\n")
      play(dir, game)
      File.write(File.join(game, "Gemfile"), "gem \"glaze\"\n", mode: "a")
      File.write(File.join(game, "main.rb"), "require 'glaze'\nputs Glaze\n")
      File.utime(Time.now + 2, Time.now + 2, File.join(game, "Gemfile"))

      play(dir, game, OFFLINE.transform_values { nil }.merge("BUNDLE_MIRROR__HTTPS://RUBYGEMS__ORG/" => server.url))

      assert_equal [*sums_of_the_engines_gems, "glaze (1.0.0) sha256=#{glaze.sha256}"].sort, sums(game)
      assert_equal "glazed\n", said_by_the_game(dir)
      server.stop
      File.utime(Time.now + 4, Time.now + 4, File.join(game, "Gemfile.lock"))
      play(dir, game)
      assert_equal "glazed\n", said_by_the_game(dir)
    end
  end

  # Has the engine build +game+ into games in +dir+, for a person whose
  # environment has +env+ too, and gives what it says.
  private def play(dir, game, env = {})
    env = bare.merge(ENV.slice("SystemDrive"), "FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1", "HOME" => dir, "USERPROFILE" => dir,
      "XDG_CACHE_HOME" => File.join(dir, "cache"), **env)
    out, status = Open3.capture2e(env, File.join(engine, @platform.executable("Engine")), game, File.join(dir, "games"), unsetenv_others: true)
    assert_equal 0, status.exitstatus, out
    out
  end

  # Bundler records no checksum of a gem that it finds installed, as a second
  # project's are when it shares a cache, but with --redownload.
  def test_the_fledge_in_an_app_locks_its_gems_for_two_projects_that_share_a_cache
    Dir.mktmpdir do |dir|
      %w[first second].each do |name|
        project = File.join(dir, name)
        FileUtils.mkdir_p(File.join(project, "vendor"))
        FileUtils.cp_r(engines_gems, File.join(project, "vendor", "cache"))
        File.write(File.join(project, "Gemfile"), GEMFILE)
        lock(engines_fledge, project, bare.merge(ENV.slice("SystemDrive"), "HOME" => dir, "USERPROFILE" => dir, "XDG_CACHE_HOME" => File.join(dir, "cache")))

        assert_equal sums_of_the_engines_gems, sums(project), name
      end
    end
  end

  def test_the_fledge_in_an_app_has_the_notices_of_its_gems
    tool = File.join(engine, "tools", "fledge", "app")

    assert_equal notices, File.read(Dir.glob("gems/fledge-*/NOTICES.txt", base: tool).map { |path| File.join(tool, path) }.first)
    %w[ferro-kdl-*/NOTICE ferro-kdl-*/LICENSES/* ferro-usage_lib-*/LICENSES/* rake-compiler-dock-*/LICENSE.txt].each do |texts|
      refute_empty Dir.glob("gems/#{texts}", base: tool), texts
    end
  end

  # A project in +dir+ whose program is +program+.
  private def game(dir, program)
    File.join(dir, "game").tap do |game|
      FileUtils.mkdir_p(game)
      File.write(File.join(game, "main.rb"), program)
      File.write(File.join(game, "fledge.kdl"), "name Game\n")
    end
  end

  # What the app of #game prints, from the folder games in +dir+.
  private def said_by_the_game(dir)
    out, status = Open3.capture2e(bare, File.join(dir, "games", "Game-#{@platform}", @platform.executable("Game")), unsetenv_others: true)
    assert_equal 0, status.exitstatus, out
    out.delete("\r")
  end

  # Has the Bundler of the fledge at +program+ lock the gems in the
  # vendor/cache of +project+, with no server and no compiler.
  private def lock(program, project, env)
    out, status = Open3.capture2e(env.merge("BUNDLE_NO_BUILD_EXTENSION" => "1"), program, "bundle", "install", "--local", "--redownload",
      chdir: project, unsetenv_others: true)
    assert_equal 0, status.exitstatus, out
  end

  # The gems that the lockfile of +project+ has checksums for, and those it
  # should have and hasn't, but for Bundler, as it lists them.
  private def sums(project)
    section = File.read(File.join(project, "Gemfile.lock"))[/^CHECKSUMS\n(.*?)^$/m, 1]
    section.lines.map(&:strip).reject { |line| line.start_with?("bundler ") }.sort
  end

  private def sums_of_the_engines_gems
    Dir.glob("*.gem", base: engines_gems).map do |name|
      path = File.join(engines_gems, name)
      "#{Gem::Package.new(path).spec.name_tuple.lock_name} sha256=#{Digest::SHA256.file(path).hexdigest}"
    end.sort
  end

  # The Gemfile of the engine, with a gem compiled for this platform and one
  # with an extension, from a host that no name server answers for.
  GEMFILE = "source \"https://gems.fledge.invalid\"\ngem \"press\"\ngem \"kiln\"\n"

  # The program of the Fledge in the engine.
  private def engines_fledge = File.join(engine, "tools", "fledge", @platform.executable("fledge"))

  # The folder with the .gem files of the engine's gems.
  private def engines_gems = File.join(File.dirname(engine), "gems")

  # The folder of an app built with build-tools, with the programs of
  # examples/engine and with two gems that no server has, built once for every
  # test of the run.
  private def engine
    fledge = self.fledge
    SharedBuilds.current.fetch("engine #{@platform}") do |work|
      project = engine_project(work)
      env = with_a_compiler.merge("XDG_CACHE_HOME" => File.join(work, "cache"))
      lock(fledge, project, env)
      signing = (@platform.os == "darwin") ? %w[--sign -] : []
      out, status = Open3.capture2e(env, fledge, "build", "--out", work, *signing, project, unsetenv_others: true)
      assert_equal 0, status.exitstatus, out
      [File.join(work, "Engine-#{@platform}")]
    end.first
  end

  private def engine_project(work)
    gems = File.join(work, "gems")
    FileUtils.mkdir_p(gems)
    FileUtils.cp(File.join(ROOT, "test", "fixtures", "ffi_library_phone", "vendor", "cache", "kiln-1.0.0.gem"), gems)
    compiled = (@platform.os == "darwin") ? { "lib/press/press.bundle" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib]) } : {}
    Dir.mktmpdir do |dir|
      FileUtils.cp(FakeGem.build(dir, "press", platform: Fledge::Packages::RubyGem.gem_platform(@platform), files: { "lib/press.rb" => "", **compiled }).path, gems)
    end
    File.join(work, "engine").tap do |project|
      FileUtils.mkdir_p(File.join(project, "vendor"))
      FileUtils.cp_r(gems, File.join(project, "vendor", "cache"))
      File.write(File.join(project, "Gemfile"), GEMFILE)
      FileUtils.cp(Dir.glob(File.join(ROOT, "examples", "engine", "*")), project)
    end
  end

  # The environment of a developer's computer, whose compiler builds a gem's
  # extension, with this test's runtime and nothing of its bundle.
  private def with_a_compiler
    ENV.to_h.reject { |name, _| name.start_with?("RUBY", "GEM_", "BUNDLE_", "BUNDLER_") }
      .merge(OFFLINE, "FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1")
  end

  # A Mac bundle's signature seals what is in it, Fledge in its tools
  # folder too: macOS holds it, whether the build signs ad hoc on its own
  # or with --sign, whose hardened runtime the tool's launcher, and the
  # compiled files of Fledge's gems, must load under. A person may rename
  # the .app, and Fledge in it still builds from it.
  def test_a_windowed_mac_app_with_build_tools_is_sealed_with_fledge_in_it
    skip "codesign is macOS's" unless @platform.os == "darwin"

    Dir.mktmpdir do |dir|
      engine = File.join(dir, "engine")
      game = File.join(dir, "game")
      FileUtils.mkdir_p([engine, game])
      File.write(File.join(engine, "main.rb"), "puts 'engine'\n")
      File.write(File.join(engine, "fledge.kdl"), "name Engine\nkind windowed\nidentifier \"com.example.Engine\"\ninstallers\nbuild-tools #true\n")
      File.write(File.join(game, "main.rb"), "puts 'game'\n")
      File.write(File.join(game, "fledge.kdl"), "name Game\n")
      env = bare.merge("FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1", "XDG_CACHE_HOME" => File.join(dir, "cache"))

      { "unsigned" => [], "signed" => %w[--sign -] }.each do |name, signing|
        out = File.join(dir, name)
        _, err, status = Open3.capture3(env, fledge, "build", "--out", out, *signing, engine, unsetenv_others: true)
        assert_equal 0, status.exitstatus, err
        bundle = File.join(out, "Engine-#{@platform}", "Engine.app")
        assert_sealed(bundle)

        contents = File.join(bundle, "Contents", "Resources")
        tool = File.join(contents, "tools", "fledge", "fledge")
        _, err, status = Open3.capture3(env, tool, "build", "--out", File.join(out, "games"), game, unsetenv_others: true)
        assert_equal 0, status.exitstatus, "#{name}: #{err}"
        said, status = Open3.capture2e(bare, File.join(out, "games", "Game-#{@platform}", "Game"), unsetenv_others: true)
        assert_equal [0, "game\n"], [status.exitstatus, said], name
        assert_sealed(bundle)

        renamed = File.join(out, "Other Name.app")
        File.rename(bundle, renamed)
        contents = File.join(renamed, "Contents", "Resources")
        _, err, status = Open3.capture3(env, File.join(contents, "tools", "fledge", "fledge"), "build", "--out", File.join(out, "renamed"), game,
          unsetenv_others: true)
        assert_equal 0, status.exitstatus, "#{name}, renamed: #{err}"
        said, status = Open3.capture2e(bare, File.join(out, "renamed", "Game-#{@platform}", "Game"), unsetenv_others: true)
        assert_equal [0, "game\n"], [status.exitstatus, said], "#{name}, renamed"
        assert_sealed(renamed)
      end
    end
  end

  private def assert_sealed(bundle)
    out, status = Open3.capture2e("codesign", "--verify", "--strict", "--deep", "--verbose=2", bundle)
    assert_predicate status, :success?, out
  end

  # A gem compiled where the app is built needs the glibc it compiled
  # with, so an app built on a newer Linux than its runtime's floor starts
  # on fewer computers than the release promises. That holds for the app a
  # release publishes, which ci.yml builds where FLEDGE_APP_OUT is set, on
  # glibc Linux in the image of the floor's glibc. An app built for any
  # other use may need the glibc of the computer it is built on. A
  # platform without glibc has neither the floor nor the line.
  def test_the_app_a_release_publishes_needs_no_newer_glibc_than_its_runtime
    skip "FLEDGE_APP_OUT isn't set, so this app isn't one a release publishes, and may need this computer's glibc" unless ENV["FLEDGE_APP_OUT"]
    floor = @platform.linux_floor(opt_in: false)
    config = File.read(File.join(built, "fledge.cfg"))

    assert_equal [floor&.glibc], [config[/^# Needs glibc (\S+) or newer/, 1]]
  end

  # An extension written in Rust records the path of each crate's source
  # whose code can panic, so it says which crates it contains, whatever
  # the notices were written from.
  def test_the_app_has_the_notices_of_what_its_rust_extensions_contain
    refute_empty rust_extensions
    rust_extensions.each do |extension|
      crates = File.binread(extension).scan(%r{registry[/\\]src[/\\][^/\\]+[/\\]([\w.+-]+)[/\\]}n).flatten.uniq

      refute_empty crates, extension
      assert_empty crates.reject { |crate| notices.include?("\n#{crate.sub(/-(?=\d+\.)/, ' ')}\n") }, extension
    end
    texts = notices.scan(/^  License text: (.*)$/).flatten
    assert_includes texts.join("\n"), "/COPYRIGHT-library.html"
    assert_empty texts.reject { |text| File.file?(File.join(built, "app", text)) }
  end

  def test_the_app_has_the_license_of_a_gem_whose_package_holds_none
    assert_includes notices, "\nThe gem elftools "
    refute_empty Dir.glob("app/notices/elftools-*/LICENSE", base: built)
  end

  # Rust's panics unwind the stack, with the system's library on macOS
  # and glibc Linux, which the extension then names, or else with one
  # linked into the extension.
  def test_the_notices_list_the_unwinder_where_an_extension_contains_one
    linked = rust_extensions.reject { |extension| File.binread(extension).match?(/libgcc_s\.so\.1|libSystem\.B\.dylib/n) }

    assert_equal linked.any?, notices.match?(/^(?:GCC|LLVM)'s .*unwind/)
  end

  # The notices of the app's Rust extensions.
  private def notices = File.read(File.join(built, "app", "NOTICES.txt"))

  # The compiled files of the app's gems that contain Rust's standard
  # library, which records the paths of its source. The file in a .dSYM
  # folder, which a Mac's linker writes, has an extension's name and
  # those paths, but only its debug data.
  private def rust_extensions
    # Matched from the app's folder, whose path may hold Windows'
    # backslashes, which a glob reads as escapes.
    found = Dir.glob("**/{gems,vendor}/**/*.{so,bundle}", base: built).reject { |file| file.include?(".dSYM/") }
    files = found.map { |file| File.join(built, file) }
    files.select { |file| File.binread(file).match?(%r{library[/\\]std[/\\]src}n) }
  end

  # The app's fledge program.
  private def fledge = File.join(built, @platform.executable("fledge"))

  # The environment of a computer with none of the developer's tools but
  # the system's: on Windows, its PATH leads to Windows alone, whose
  # System32 has tar.
  private def bare
    temporary = ENV.slice("TMPDIR", "TEMP", "TMP").merge(OFFLINE)
    return temporary.merge("PATH" => "/usr/bin:/bin:/usr/sbin:/sbin") unless @platform.windows?

    root = ENV.fetch("SystemRoot")
    temporary.merge("SystemRoot" => root, "PATH" => File.join(root, "System32"))
  end

  # The folder fledge build wrote for Fledge's project, built once for
  # every test of the run (SharedBuilds), in the folder FLEDGE_APP_OUT
  # names when it is set, as ci.yml sets it to keep the app it tested.
  private def built
    SharedBuilds.current.fetch("fledge_app #{@platform}") do |work|
      err = StringIO.new
      env = ENV.to_h.merge(OFFLINE, "FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1",
        "XDG_CACHE_HOME" => File.join(work, "cache"))
      out = ENV.fetch("FLEDGE_APP_OUT") { File.join(work, "dist") }
      status = FledgeApp.build(root: ROOT, work:, out:, env:, out_io: StringIO.new, err:)

      assert_equal 0, status, err.string
      [File.join(out, "fledge-#{@platform}")]
    end.first
  end
end
