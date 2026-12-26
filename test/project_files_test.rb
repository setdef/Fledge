# frozen_string_literal: true

require_relative "test_helper"

# What of a project's folder ships in its app (Fledge::ProjectFiles).
# test/integration/ignored_files_test.rb asks git what it ignores; here a
# list says it.
class ProjectFilesTest < Minitest::Test
  # A Fledge::IgnoredFiles whose answer is +paths+.
  Ignored = Struct.new(:paths) do
    def holder(path) = paths.find { |name| path == name || path.start_with?("#{name}/") }
  end

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def write(path, content = "")
    full = File.join(@dir, "app", path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, content)
    full
  end

  def files(*ignored, skip: [])
    Fledge::ProjectFiles.new(Fledge::App.at(File.join(@dir, "app"), home: File.join(@dir, "home")), ignored: Ignored.new(ignored), skip:)
  end

  def test_entries_leave_out_git_bundlers_own_folders_and_skipped_paths
    write("main.rb")
    write("helper.rb")
    write(".env.example")
    %w[.git/HEAD .bundle/config vendor/bundle/ruby/x.rb vendor/cache/x.gem dist/old/x].each { |path| write(path) }
    write("vendor/keep.rb")

    paths = files.entries(skip: [File.join(@dir, "app/dist")]).map(&:path)

    assert_equal %w[.env.example helper.rb main.rb vendor vendor/keep.rb], paths
  end

  # A folder a build went to holds a cache directory tag, and stays out
  # of every later build, wherever that one goes.
  def test_entries_leave_out_each_folder_a_cache_directory_tag_marks
    write("main.rb")
    write("dist/index.html", "the app's own")
    write("dist-deb/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55\n")
    write("dist-deb/App-x86_64-linux.deb")
    write("tmp/builds/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55\n")
    write("tmp/builds/App-x86_64-linux/fledge.cfg")
    write("notes/CACHEDIR.TAG", "not a tag\n")

    paths = files.entries.map(&:path)

    assert_equal %w[dist dist/index.html main.rb notes notes/CACHEDIR.TAG tmp], paths
  end

  # A submodule's .git is a file that leads to the repository above it,
  # and a clone's is every revision of it.
  def test_entries_leave_out_the_git_of_every_repository_in_the_project
    %w[main.rb engine/.git engine/a.c clone/.git/HEAD clone/b.rb].each { |path| write(path) }

    assert_equal %w[clone clone/b.rb engine engine/a.c main.rb], files.entries.map(&:path)
  end

  def test_entries_leave_out_what_git_ignores_and_a_note_lists_it
    %w[main.rb .env log/a.log log/b/c.log lib/a.rb lib/a.o].each { |path| write(path) }
    project = files(".env", "log", "lib/a.o")

    assert_equal %w[lib lib/a.rb main.rb], project.entries.map(&:path)
    assert_equal [
"Leaving out what git ignores: .env, log/, and lib/a.o. " \
  "If the app needs one, name it in fledge.kdl, as in ship-ignored \"public/assets\"",
], project.notes
  end

  def test_a_project_with_nothing_git_ignores_gets_no_note
    write("main.rb")
    project = files
    project.entries

    assert_empty project.notes
  end

  # What never ships for another reason would be noise in the note.
  def test_a_note_lists_only_what_would_have_shipped
    %w[main.rb vendor/bundle/x.rb dist/app .git/HEAD].each { |path| write(path) }
    project = files("vendor/bundle", "dist")
    project.entries(skip: [File.join(@dir, "app/dist")])

    assert_empty project.notes
  end

  def test_a_file_or_folder_ship_ignored_lists_ships
    write("fledge.kdl", "ship-ignored \"public/assets\" \"config/build.txt\"\n")
    %w[main.rb public/assets/app.css public/uploads/a.png config/build.txt config/key.txt].each { |path| write(path) }
    project = files("public", "config/build.txt", "config/key.txt")

    assert_equal %w[config config/build.txt fledge.kdl main.rb public public/assets public/assets/app.css], project.entries.map(&:path)
    assert_includes project.notes.first, "Leaving out what git ignores: config/key.txt and public/uploads/. "
  end

  # Git ignores a path on one computer and not on another, such as by a
  # developer's own excludes file, so a name it does not ignore is no
  # mistake.
  def test_ship_ignored_may_list_what_git_does_not_ignore
    write("fledge.kdl", "ship-ignored \"public\"\n")
    write("public/app.css")
    write("main.rb")

    assert_includes files.entries.map(&:path), "public/app.css"
  end

  def test_ship_ignored_does_not_undo_the_other_rules
    write("main.rb")
    write("out/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55\n")
    write("out/assets/app.css")
    write("vendor/cache/x.gem")
    write("fledge.kdl", "ship-ignored \"out/assets\" \"vendor/cache\" \"main.rb\"\n")

    error = assert_raises(Fledge::Error) { files("out").entries }

    assert_equal "#{File.join(@dir, 'app/fledge.kdl')}: ship-ignored lists out/assets and vendor/cache, which would not ship. " \
      "Nothing ships from .git, Bundler's folders (.bundle, vendor/bundle, vendor/cache), fledge vendor's (vendor/fledge), the folder the build writes to, or a folder " \
      "that holds a CACHEDIR.TAG. A path's capitals must be the folder's own, too.", error.message
  end

  # The folder this build goes to, a tagged folder, and the folders no app
  # holds are the project's to name, whatever git ignores, so a part of a
  # build that reads the project's files asks here and writes no list of
  # its own.
  def test_it_says_which_paths_it_never_ships_whatever_git_ignores
    write("main.rb")
    write("built/old/App.so")
    write("tagged/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55\n")
    write("notes/CACHEDIR.TAG", "not a tag\n")
    write("gems/g/.git/HEAD")
    write("vendor/bundle/x.rb")
    project = files("tmp", skip: [File.join(@dir, "app/built")])

    assert(%w[built tagged .bundle vendor/bundle vendor/cache gems/g/.git].all? { |path| project.never_ships?(path) })
    refute(%w[main.rb notes notes/CACHEDIR.TAG tmp vendor].any? { |path| project.never_ships?(path) })
  end

  # Many gems ignore their Gemfile.lock. The app runs its programs with
  # the gems the lockfile locks, so it has these three or doesn't start.
  def test_the_programs_the_gemfile_and_its_lockfile_ship_though_git_ignores_them
    write("fledge.kdl", "program \"build/cli.rb\"\nprogram \"main.rb\"\n")
    %w[main.rb build/cli.rb build/notes.txt Gemfile Gemfile.lock].each { |path| write(path) }
    project = files("build", "Gemfile.lock")

    assert_equal %w[Gemfile Gemfile.lock build build/cli.rb fledge.kdl main.rb], project.entries.map(&:path)
    assert_equal [
      "Shipping Gemfile.lock and build/cli.rb, which git ignores, because the app can't run without them",
      "Leaving out what git ignores: build/notes.txt. If the app needs one, name it in fledge.kdl, as in ship-ignored \"public/assets\"",
], project.notes
  end

  def test_what_the_build_found_the_app_needs_ships
    %w[main.rb gems/a/tmp/lib/liba.so gems/a/tmp/liba.o].each { |path| write(path) }
    project = files("gems/a/tmp")

    assert_includes project.entries(needs: ["gems/a/tmp/lib/liba.so"]).map(&:path), "gems/a/tmp/lib/liba.so"
    assert_equal "Shipping gems/a/tmp/lib/liba.so, which git ignores, because the app can't run without it", project.notes.first
    assert_equal [nil, "gems/a/tmp"], ["main.rb", "gems/a/tmp/liba.o"].map { |path| project.left_out(path) }
  end

  def test_a_note_lists_the_nearest_names_first_and_counts_the_rest
    names = [*("a".."i").map { |name| "z/#{name}.log" }, ".env", "b.log", "a.log"]

    assert_equal ".env, a.log, b.log, z/a.log, z/b.log, z/c.log, z/d.log, z/e.log, z/f.log, z/g.log, and 2 more", Fledge::ProjectFiles::Note.listed(names.shuffle)
  end

  # A name is somebody else's text, and a terminal obeys what some
  # characters ask.
  def test_a_note_escapes_a_name_a_terminal_would_act_on
    assert_equal "\"\\e]0;x\\a\", \"a\\nb\", and caf\u00e9", Fledge::ProjectFiles::Note.listed(["caf\u00e9", "a\nb", "\e]0;x\a"])
    assert_equal "\"\\u202Egnp\" and \"\\xFF\"", Fledge::ProjectFiles::Note.listed(["\u202egnp", "\xFF"])
  end

  def test_a_link_to_a_folder_is_listed_as_a_file_is
    skip "a Windows account may not be allowed to make a link" if Gem.win_platform?

    write("main.rb")
    write("lib/a.rb")
    File.symlink("lib", File.join(@dir, "app/link"))
    project = files("link")
    project.entries

    assert_includes project.notes.first, "Leaving out what git ignores: link. "
  end
end
