# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/git_repos"

# What git ignores in a folder (Fledge::IgnoredFiles), asked of real git.
class IgnoredFilesTest < Minitest::Test
  # The composed and the decomposed spelling of one name, é.env.
  COMPOSED = "\u00e9.env"
  DECOMPOSED = "e\u0301.env"

  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @root = File.join(@dir, "app")
    FileUtils.mkdir_p(@root)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def write(path, content = "x\n", root: @root)
    full = File.join(root, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, content)
    full
  end

  def repository(root = @root, ignore: nil)
    FakeRepo.git(root, "init", "--quiet")
    write(".gitignore", ignore, root:) if ignore
  end

  # What git ignores of +paths+ in the folder, as IgnoredFiles#holder gives it.
  def holders(*paths, root: @root)
    ignored = Fledge::IgnoredFiles.new(root)
    paths.to_h { |path| [path, ignored.holder(path)] }
  end

  # Runs the block with +changes+ made to the environment.
  def with_env(changes)
    saved = changes.keys.to_h { |name| [name, ENV.fetch(name, nil)] }
    ENV.update(changes)
    yield
  ensure
    ENV.update(saved)
  end

  def test_a_path_is_ignored_by_its_own_name_or_by_a_folder_that_holds_it
    repository(ignore: ".env\n/log/\n*.o\n")
    %w[.env log/2026/12.log lib/a.o lib/a.rb].each { |path| write(path) }

    assert_equal({ ".env" => ".env", "log" => "log", "log/2026/12.log" => "log", "lib/a.o" => "lib/a.o", "lib/a.rb" => nil, "lib" => nil },
      holders(".env", "log", "log/2026/12.log", "lib/a.o", "lib/a.rb", "lib"))
  end

  # Git lists a folder whose every file is ignored as it lists an ignored
  # folder, though a file added there later would be part of the project.
  def test_a_folder_that_holds_only_ignored_files_is_not_ignored_itself
    repository(ignore: "*.secret\n")
    write("config/keys/a.secret")

    assert_equal({ "config" => nil, "config/keys" => nil, "config/keys/a.secret" => "config/keys/a.secret" },
      holders("config", "config/keys", "config/keys/a.secret"))
  end

  def test_a_file_git_tracks_is_not_ignored_whatever_a_pattern_says
    repository(ignore: "*.dll\n")
    write("vendor/kept.dll")
    write("vendor/built.dll")
    FakeRepo.git(@root, "add", "--force", "vendor/kept.dll")

    assert_equal({ "vendor/kept.dll" => nil, "vendor/built.dll" => "vendor/built.dll" }, holders("vendor/kept.dll", "vendor/built.dll"))
  end

  def test_the_rules_are_every_one_git_reads
    repository(ignore: "top.txt\n")
    write("lib/.gitignore", "nested.txt\n")
    write(".git/info/exclude", "excluded.txt\n")
    global = write("global", "[core]\n\texcludesFile = #{write('ignore', "personal.txt\n", root: @dir)}\n", root: @dir)
    %w[top.txt lib/nested.txt excluded.txt personal.txt].each { |path| write(path) }

    found = with_env("GIT_CONFIG_GLOBAL" => global) { holders("top.txt", "lib/nested.txt", "excluded.txt", "personal.txt") }

    assert_empty(found.select { |_, holder| holder.nil? })
  end

  # A project may be one folder of a larger repository, whose rules hold
  # in it.
  def test_a_folder_below_the_repositorys_top_is_asked_about_alone
    repository(@dir, ignore: "*.log\n/app/tmp/\n")
    write("run.log")
    write("tmp/x")
    write("other/run.log", root: @dir)

    assert_equal({ "run.log" => "run.log", "tmp/x" => "tmp" }, holders("run.log", "tmp/x"))
  end

  # Git treats another repository inside one, a submodule or a clone, as
  # one name, and says nothing of what is in it.
  def test_a_repository_inside_the_folder_is_asked_about_its_own_files
    repository(ignore: "*.log\n/clones/\n")
    repository(File.join(@root, "engine"), ignore: ".token\n")
    repository(File.join(@root, "clones/tool"), ignore: "nothing\n")
    %w[engine/.token engine/run.log engine/src/a.c clones/tool/a.rb].each { |path| write(path) }

    assert_equal({ "engine/.token" => "engine/.token", "engine/run.log" => nil, "engine/src/a.c" => nil, "clones/tool/a.rb" => "clones" },
      holders("engine/.token", "engine/run.log", "engine/src/a.c", "clones/tool/a.rb"))
  end

  # As in a container that got a copy of the project without .git.
  def test_a_folder_in_no_repository_is_read_by_its_gitignore_files
    write(".gitignore", ".env\n")
    write("lib/.gitignore", "*.o\n")
    %w[.env main.rb lib/a.o].each { |path| write(path) }

    assert_equal({ ".env" => ".env", "main.rb" => nil, "lib/a.o" => "lib/a.o" }, holders(".env", "main.rb", "lib/a.o"))
  end

  # A repository that ignores the folder, as a home folder kept in one may
  # ignore everything, says nothing of which of its files matter.
  def test_a_folder_its_repository_ignores_is_read_by_its_own_gitignore_files
    repository(@dir, ignore: "*\n")
    write("main.rb")
    assert_equal({ "main.rb" => nil }, holders("main.rb"))

    write(".gitignore", ".env\n")
    write(".env")
    assert_equal({ ".env" => ".env", "main.rb" => nil }, holders(".env", "main.rb"))
  end

  # No git runs for it, so a computer without git builds it.
  def test_a_folder_with_no_repository_and_no_gitignore_needs_no_git
    write(".env")
    FileUtils.mkdir_p(File.join(@root, ".git"))

    assert_equal({ ".env" => nil }, with_env("PATH" => @dir) { holders(".env") })
  end

  # A gem may ship a .gitignore, as mini_portile2 does, and the folder an
  # earlier build left in the project holds the gems' files, as Bundler's
  # folder does.
  def test_a_gitignore_in_a_folder_that_never_ships_needs_no_git
    write("main.rb")
    Fledge::CacheTag.make_folder(File.join(@root, "dist"))
    write("dist/app/gems/mini_portile2-2.8.9/.gitignore", "tmp\n")
    write("out/app/.gitignore")
    write("vendor/bundle/ruby/gems/.gitignore")

    assert_equal %w[main.rb vendor], shipped_without_git(skip: [File.join(@root, "out")])
  end

  def test_a_gitignore_in_a_folder_that_could_ship_needs_git
    write("main.rb")
    write("lib/tools/.gitignore", "*.o\n")

    error = assert_raises(Fledge::Error) { shipped_without_git }

    assert_match(/\Afledge could not run git /, error.message)
  end

  # What an app gets of the project on a computer with no git.
  def shipped_without_git(skip: [])
    app = Fledge::App.at(@root, home: File.join(@dir, "home"))
    with_env("PATH" => @dir) { Fledge::ProjectFiles.new(app, skip:).ask.entries.map(&:path) }
  end

  def test_git_is_asked_for_by_name_when_the_computer_has_none
    write(".gitignore", ".env\n")

    error = assert_raises(Fledge::Error) { with_env("PATH" => @dir) { Fledge::IgnoredFiles.new(@root).ask } }

    assert_match(/\Afledge could not run git \(.*\)\. An app leaves out the files git ignores, and only git can say which those are\. Install git/, error.message)
    assert_includes error.message, "or build a copy of the folder that has no .git and no .gitignore in it, which ships whole."
  end

  # Git refuses a repository that belongs to another user, as a checkout
  # mounted in a container may, and says how to allow it. The variable is
  # one git's own tests set. Git skips the check for a directory that the
  # system or the user's configuration trusts, as the system configuration
  # of GitHub's Ubuntu runners trusts every one, so the test gives git none.
  def test_a_repository_git_refuses_fails_with_what_git_says
    repository(ignore: ".env\n")

    untrusting = { "GIT_TEST_ASSUME_DIFFERENT_OWNER" => "1", "GIT_CONFIG_SYSTEM" => File::NULL, "GIT_CONFIG_GLOBAL" => File::NULL }
    error = assert_raises(Fledge::Error) { with_env(untrusting) { Fledge::IgnoredFiles.new(@root).ask } }

    assert_match(/\Agit could not say which files it ignores in #{Regexp.escape(@root)}, which an app leaves out:\nfatal: detected dubious ownership/, error.message)
    assert_includes error.message, "git config --global --add safe.directory"
  end

  def test_a_repository_whose_index_is_damaged_fails_with_what_git_says
    repository(ignore: ".env\n")
    write(".git/index", "not an index, and longer than the header git reads first\n")

    assert_match(/which an app leaves out:\n.*index/m, assert_raises(Fledge::Error) { Fledge::IgnoredFiles.new(@root).ask }.message)
  end

  # Git runs a hook with GIT_DIR and the rest naming the hook's repository,
  # which a build the hook starts inherits.
  def test_a_build_that_a_git_hook_starts_asks_about_the_projects_repository
    repository(ignore: ".env\n")
    write(".env")
    other = File.join(@dir, "other")
    repository(other, ignore: "main.rb\n")
    write("main.rb")
    hook = { "GIT_DIR" => File.join(other, ".git"), "GIT_WORK_TREE" => other, "GIT_INDEX_FILE" => File.join(other, ".git/index"), "GIT_PREFIX" => "lib/" }

    assert_equal({ ".env" => ".env", "main.rb" => nil }, with_env(hook) { holders(".env", "main.rb") })
  end

  # A repository's own configuration can name a program for git to run when
  # it reads the index, and the project may be one somebody else wrote.
  def test_a_program_the_repositorys_configuration_names_is_not_run
    repository(ignore: ".env\n")
    FakeRepo.git(@root, "add", ".gitignore")
    FakeRepo.git(@root, "config", "core.fsmonitor", "touch ran; echo")

    Fledge::IgnoredFiles.new(@root).ask

    refute_path_exists File.join(@root, "ran")
  end

  # macOS keeps a name as it was written, and git there gives it composed.
  def test_a_name_is_the_same_however_its_accents_are_written
    repository(ignore: "*.env\n")
    write(DECOMPOSED)
    on_disk = Dir.children(@root).grep(/\.env\z/).first

    assert_equal on_disk, holders(on_disk)[on_disk]
    assert_equal Fledge::IgnoredFiles.spelled(COMPOSED), Fledge::IgnoredFiles.spelled(DECOMPOSED)
    assert_equal "\xFF.env".b, Fledge::IgnoredFiles.spelled("\xFF.env"), "a name that is not UTF-8 stays as it is"
  end

  # Git for Windows passes over a longer path, with a warning and success.
  def test_a_path_longer_than_windows_usual_limit_is_ignored_too
    repository(ignore: "*.secret\n")
    path = [*Array.new(5) { "d" * 60 }, "a.secret"].join("/")
    write(path)

    assert_equal({ path => path }, holders(path))
  end

  def test_a_name_may_hold_a_line_break
    skip "Windows' names hold no line break" if Gem.win_platform?

    repository(ignore: "a*\n")
    write("a\nb")
    assert_equal({ "a\nb" => "a\nb" }, holders("a\nb"))
  end
end
