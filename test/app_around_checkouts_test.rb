# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/app_with_fledge"

# The gems from git that a build takes from the app that its Fledge is in
# (Fledge::AppAround), on a computer that reaches neither their repository
# nor a copy of it. "alpha" is Ruby alone, and "beta" has an extension, both
# in one repository.
class AppAroundCheckoutsTest < Minitest::Test
  include AppWithFledge

  EXTENSION = "ext/extconf.rb"

  def setup
    super
    @repo, @revision = FakeRepo.write(@dir, "Monorepo", extensions: { "beta" => [EXTENSION] }, gems: {
      "alpha" => { "lib/alpha.rb" => "# alpha\n", "LICENSE" => "MIT\n" },
      "beta" => { "lib/beta.rb" => "# beta\n", EXTENSION => "raise 'compiled'\n" },
    })
  end

  def git_gem(name, **) = Fledge::GitGem.new(name:, version: "1.0", uri: @repo, revision: @revision, glob: "gems/*/*.gemspec", ref: nil, submodules: false, **)

  # The app +name+, which locks the gems called +gems+ from the repository.
  def git_app(name, *gems, revision: @revision, **)
    lines = gems.map { |gem| "gem \"#{gem}\", git: #{@repo.inspect}, branch: \"trunk\", glob: \"gems/*/*.gemspec\"\n" }.join
    root = app(name, gemfile: lines, lock_dependencies: gems.map { |gem| "#{gem}!" }, **)
    lock = File.join(root, "Gemfile.lock")
    text = File.read(lock).sub("CHECKSUMS\n", "CHECKSUMS\n#{gems.map { |gem| "  #{gem} (1.0)\n" }.join}")
    File.write(lock, "GIT\n  remote: #{@repo}\n  revision: #{revision}\n  branch: trunk\n  glob: gems/*/*.gemspec\n  specs:\n" \
      "#{gems.map { |gem| "    #{gem} (1.0)\n" }.join}\n#{text}")
    root
  end

  # Engine with both gems, and beta compiled for it.
  def git_engine
    root = git_app("engine", "alpha", "beta", config: "build-tools #true\n")
    beta = git_gem("beta")
    Vendored.keep_packages_for_mac(root, @runtimes, { beta => Fledge::GitPackage.new(beta, @repo) }, content: MACHO)
    status, err = build_with({}, root)
    assert_equal 0, status, err
    File.join(@dir, "dist", ENGINE)
  end

  # Takes the repository, and every copy that a build fetched, away.
  def lose_the_repository
    FileUtils.rm_rf([@repo, File.join(@dir, "cache", "fledge", "git")])
  end

  def scope = "Monorepo-#{@revision[0, 12]}"

  def around(folder)
    Fledge::AppAround.find(File.join(folder, "tools", "fledge", "app", "gems", "fledge-#{Fledge::VERSION}").tap { |path| FileUtils.mkdir_p(path) })
  end

  def test_gems_from_git_that_the_app_has_need_no_repository
    folder = git_engine
    lose_the_repository

    status, err = build_with({ around: around(folder) }, git_app("game", "alpha", "beta"))

    assert_equal 0, status, err
    assert_includes err, "Using beta 1.0 from Engine, compiled earlier\n"
    refute_includes err, "Fetching"
    files = %w[Engine Game].map do |name|
      Dir.chdir(File.join(@dir, "dist", "#{name}-arm64-darwin", GEM_DIR)) do
        Dir.glob("bundler/**/*").select { |path| File.file?(path) }.to_h { |path| [path, File.binread(path)] }
      end
    end
    assert_equal files.first, files.last
    assert_equal ["# alpha\n", MACHO], files.last.values_at("bundler/gems/#{scope}/gems/alpha/lib/alpha.rb", "bundler/gems/#{scope}/gems/beta/lib/beta/beta.bundle")
  end

  # A gem of Ruby alone is the same on every system.
  def test_a_build_for_another_platform_takes_the_gems_that_are_ruby_alone
    folder = git_engine
    lose_the_repository

    status, err = build_with({ around: around(folder) }, git_app("game", "alpha"), "--target", "aarch64-linux")

    assert_equal 0, status, err
    assert_equal "# alpha\n", File.read(File.join(@dir, "dist/Game-aarch64-linux", GEM_DIR, "bundler/gems", scope, "gems/alpha/lib/alpha.rb"))
  end

  def test_fledge_vendor_takes_the_gems_that_are_ruby_alone
    folder = git_engine
    lose_the_repository
    out = StringIO.new
    err = StringIO.new
    env = { "FLEDGE_RUNTIME_DIR" => @runtimes, "XDG_CACHE_HOME" => File.join(@dir, "cache") }

    status = Fledge::CLI::Vendor.new(out:, err:, env:, host: Gem::Platform.new(MAC), sums: FakeRuntime.sums(@runtimes), gemspec_loads: NO_GEMSPEC_LOADS,
      around: around(folder)).perform(Fledge::CLI::Vendor::Options.new(path: git_app("game", "alpha"), prune: false))

    assert_equal [0, ""], [status, out.string], err.string
  end

  # The app's files of a gem with an extension are those of its system.
  def test_a_build_for_another_platform_fetches_a_gem_with_an_extension
    app = around(git_engine)
    lose_the_repository

    status, err = build_with({ around: app }, git_app("game", "beta"), "--target", "aarch64-linux")

    assert_equal 1, status, err
    assert_includes err, "Fetching #{@repo}\n"

    assert_nil app.checkout(git_gem("beta"), compiled: false)
    refute_nil app.checkout(git_gem("beta"))
    refute_nil app.checkout(git_gem("alpha"), compiled: false)
  end

  def test_only_the_locked_revision_with_the_same_submodules_is_the_apps
    app = around(git_engine)

    assert_nil app.checkout(git_gem("alpha", revision: "#{@revision[0, 12]}#{'0' * 28}"))
    assert_nil app.checkout(git_gem("alpha", submodules: true))
    assert_nil app.checkout(git_gem("gamma"))
  end

  def test_an_app_built_with_submodules_has_the_gem_with_them
    folder = git_engine
    lockfile = File.join(folder, "app", "Gemfile.lock")
    File.write(lockfile, File.read(lockfile).sub("  specs:\n    alpha", "  submodules: true\n  specs:\n    alpha"))
    app = around(folder)

    assert_nil app.checkout(git_gem("alpha"))
    refute_nil app.checkout(git_gem("alpha", submodules: true))
  end

  def test_an_app_with_no_gemfile_has_no_gem_from_git
    root = FakeApp.write(@dir, "bare")
    status, err = build_with({}, root)
    assert_equal 0, status, err

    assert_nil around(Dir.glob(File.join(@dir, "dist", "*-arm64-darwin")).first).checkout(git_gem("alpha"))
  end

  # A Fledge::NativeBuild that notes what it is asked to compile.
  Native = Struct.new(:platform, :asked) do
    def call(packages, build_args:, only:)
      self.asked = [packages, only]
      packages
    end
  end

  def compiler(folder, native)
    ruby = Fledge::VendoredGems::Origin::Ruby.new(version: "4.1.0", archive: Digest::SHA256.file(File.join(@runtimes, FakeRuntime::OUTFIT)).hexdigest)
    git = Fledge::GitCheckout.new(cache: File.join(@dir, "cache", "fledge", "git"), work: File.join(@dir, "work"))
    [around(folder).compiler(native, ruby:, floor: nil, git:, log: @log = StringIO.new), git]
  end

  # A build may need any file of the repository, and the app has the gem's
  # folder alone, with what its build left there.
  def test_a_gem_that_is_compiled_again_comes_from_its_repository_with_every_gem_of_it
    folder = git_engine
    native = Native.new(Fledge::Platform.find("arm64-darwin"))
    compiler, git = compiler(folder, native)
    gems = %w[alpha beta].map { |name| git_gem(name) }
    packages = gems.to_h { |gem| [gem, Fledge::GitPackage.new(gem, around(folder).checkout(gem))] }

    compiler.call(packages, build_args: { "beta" => ["--other"] })

    assert_equal native.platform, compiler.platform
    given, only = native.asked
    assert_equal ["beta"], only.map(&:name)
    assert_equal [git.checkout(gems.first)] * 2, given.values.map(&:checkout)
    assert_equal ["Engine's beta was compiled with other build options than Bundler's settings have for beta (build.beta), so this build compiles beta 1.0"],
      @log.string.lines(chomp: true)
  end

  def test_an_app_for_another_platform_leaves_the_compiler_as_it_is
    native = Native.new(Fledge::Platform.find("aarch64-linux"))

    assert_same native, compiler(git_engine, native).first
  end

  def test_a_fledge_in_no_app_has_nothing
    none = Fledge::AppAround::None.new
    native = Object.new

    assert_same native, none.compiler(native, ruby: nil)
    assert_equal [false, nil, nil, nil], [none.compiled_for?(Fledge::Platform.local), none.checkout(git_gem("alpha")), none.libraries, none.dlls]
  end
end
