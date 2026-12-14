# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/gems"
require_relative "../support/git_repos"
require "stringio"

# A whole build of a project in a git repository, through real streams:
# what it leaves out on git's account, what it ships though git ignores
# it, and what it says of both. The runtimes are fake.
class IgnoredBuildTest < Minitest::Test
  # What a project of my_app holds that git ignores.
  IGNORED = { ".env" => "TOKEN=secret\n", "log/app.log" => "a line\n", "public/assets/app.css" => "a{}\n", "notes.txt" => "mine\n" }.freeze

  # What else it holds: a repository of its own, engine, and the rules.
  PROJECT = {
    "main.rb" => "",
    "engine/a.c" => "",
    "engine/.token" => "secret\n",
    "engine/.gitignore" => ".token\n",
    ".gitignore" => "Gemfile.lock\n.env\n/log/\n/public/\n/notes.txt\n/dist/\n",
  }.freeze

  # A gem outside the project, whose gemspec lists one file git ignores.
  ELSEWHERE = {
    ".gitignore" => ".env\n/tmp/\n/data/\n*.so\n",
    ".env" => "TOKEN=secret\n",
    "tmp/a/b.o" => "an object",
    "data/built.txt" => "a table\n",
    "lib/elsewhere.so" => "a library",
    "lib/elsewhere.rb" => "",
    "shaders/blur.glsl" => "a shader",
    "elsewhere.gemspec" => <<~RUBY,
      Gem::Specification.new do |spec|
        spec.name = "elsewhere"
        spec.version = "1.0"
        spec.summary = "x"
        spec.authors = ["x"]
        spec.files = ["lib/elsewhere.rb", "data/built.txt"]
      end
    RUBY
  }.freeze

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @runtimes = File.join(@dir, "runtimes")
    FileUtils.mkdir_p(@runtimes)
    FakeRuntime.write(@runtimes, Fledge::Platform.find("x86_64-linux"))
    FakeRuntime.write_mobile(@runtimes, Fledge::MobilePlatform.find("android"))
    @root = FakeProject.write(@dir)
    write(IGNORED)
    write(PROJECT)
    [@root, File.join(@root, "engine")].each { |folder| FakeRepo.git(folder, "init", "--quiet") }
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def write(files, root = @root)
    files.each do |path, content|
      full = File.join(root, path)
      FileUtils.mkdir_p(File.dirname(full))
      File.binwrite(full, content)
    end
  end

  # The absolute path of +path+, as a build run in @root prints it.
  def absolute(path)
    Dir.chdir(@root) { File.expand_path(path) }
  end

  def build(*argv, phone: nil)
    out = StringIO.new
    err = StringIO.new
    env = { "FLEDGE_RUNTIME_DIR" => @runtimes, "XDG_CACHE_HOME" => File.join(@dir, "cache") }
    command = Fledge::CLI::Build.new(out:, err:, env:, host: Gem::Platform.new("x86_64-linux"), sums: FakeRuntime.sums(@runtimes),
      gemspec_loads: NO_GEMSPEC_LOADS, phone: phone && Fledge::MobilePlatform.find(phone))
    status = Dir.chdir(@root) { command.call(argv) }
    [out.string, err.string, status]
  end

  # The project's files in the app at +folder+.
  def shipped(folder)
    app = File.join(@root, folder, "app")
    Dir.glob("**/*", File::FNM_DOTMATCH, base: app).select { |path| File.file?(File.join(app, path)) }.sort
  end

  def test_a_build_leaves_out_what_git_ignores_and_says_so
    out, err, status = build("exe/my_app")

    assert_equal [0, "#{absolute('dist/MyApp-x86_64-linux.tar.gz')}\n"], [status, out], err
    assert_equal <<~ERR, err
      Shipping Gemfile.lock, which git ignores, because the app can't run without it
      Leaving out what git ignores: .env, log/, notes.txt, public/, and engine/.token. If the app needs one, name it in fledge.kdl, as in ship-ignored "public/assets"
    ERR
    assert_equal %w[.bundle/config .gitignore Gemfile Gemfile.lock engine/.gitignore engine/a.c exe/my_app lib/my_app.rb main.rb my_app.gemspec],
      shipped("dist/MyApp-x86_64-linux")
  end

  def test_the_files_fledge_kdl_lists_ship
    write({ "fledge.kdl" => "ship-ignored \"public/assets\" \"notes.txt\"\n" })

    _, err, status = build("exe/my_app")

    assert_equal 0, status, err
    assert_equal %w[notes.txt public/assets/app.css], shipped("dist/MyApp-x86_64-linux") & IGNORED.keys
    assert_includes err, "Leaving out what git ignores: .env, log/, and engine/.token. "
  end

  def test_a_phones_project_leaves_them_out_too
    lockfile = File.read(File.join(@root, "Gemfile.lock")).sub("PLATFORMS\n", "PLATFORMS\n  ruby\n")
    write({ "fledge.kdl" => "identifier \"com.example.MyApp\"\n", "Gemfile.lock" => lockfile })

    _, err, status = build("exe/my_app", phone: "android")

    assert_equal 0, status, err
    assert_includes err, "Leaving out what git ignores: .env, log/, notes.txt, public/, and engine/.token. "
    assert_empty shipped("dist/MyApp-android/fledge") & [*IGNORED.keys, "engine/.token"]
  end

  # It says so before it looks for a runtime, so that a build that can't
  # succeed downloads and compiles nothing.
  def test_a_path_fledge_kdl_lists_that_is_not_there_fails_the_build
    write({ "fledge.kdl" => "ship-ignored \"public/asset\"\n" })

    out, err, status = build("exe/my_app")

    assert_equal [1, ""], [status, out]
    assert_equal "fledge build: #{File.join(@root, 'fledge.kdl')}: ship-ignored lists public/asset, and the project has nothing there. " \
      "Make it before you build, or correct the path, which is that of one file or folder and not a pattern.\n", err
  end

  def test_a_build_git_cant_answer_fails_before_it_looks_for_a_runtime
    FileUtils.rm_rf(@runtimes)
    FileUtils.mkdir_p(@runtimes)
    File.write(File.join(@root, ".git/config"), "[core\n")

    out, err, status = build("exe/my_app")

    assert_equal [1, ""], [status, out]
    assert_match(/\Afledge build: git could not say which files it ignores in #{Regexp.escape(@root)}, which an app leaves out:\nfledge build: fatal: /, err)
  end

  # A gem the project takes from a folder beside it: the folder is one its
  # developer works in too, so git is asked in it, and the gem's gemspec,
  # which ship-ignored can't speak for, says what the gem has all the same.
  def test_a_path_gem_from_outside_the_project_ships_what_its_gemspec_lists_of_what_git_ignores
    folder = File.join(@dir, "elsewhere")
    write(ELSEWHERE, folder)
    FakeRepo.git(folder, "init", "--quiet")
    File.write(File.join(@root, "Gemfile"), "source \"https://rubygems.org\"\ngem \"elsewhere\", path: \"../elsewhere\"\n")
    File.write(File.join(@root, "Gemfile.lock"), "PATH\n  remote: ../elsewhere\n  specs:\n    elsewhere (1.0)\n\nGEM\n  remote: https://rubygems.org/\n  specs:\n\n" \
      "PLATFORMS\n  ruby\n  x86_64-linux\n\nDEPENDENCIES\n  elsewhere!\n")

    [nil, "android"].each do |phone|
      write({ "fledge.kdl" => "identifier \"com.example.MyApp\"\n" })
      _, err, status = build("exe/my_app", phone:)

      assert_equal 0, status, err
      assert_includes err, "Leaving out of elsewhere 1.0 what git ignores: .env and tmp/. If the gem needs one, list it in its gemspec's files. " \
        "What its compiled files load ships already\n"
      assert_equal %w[.gitignore data/built.txt elsewhere.gemspec lib/elsewhere.rb lib/elsewhere.so shaders/blur.glsl],
        shipped(phone ? "dist/MyApp-android/fledge" : "dist/MyApp-x86_64-linux").grep(%r{\Avendor/cache/elsewhere/}).map { |path| path.delete_prefix("vendor/cache/elsewhere/") }
    end
  end
end
