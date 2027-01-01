# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/git_repos"
require_relative "support/gems"

# What the linkage check reads of a git or path gem (#gem_files): the
# files its gemspec lists, which are what a RubyGems install of it
# holds, and every file under its require paths, which Ruby can load
# whether listed or not; a test's compiled fixture elsewhere in the
# folder is neither.
class GemFilesTest < Minitest::Test
  FILES = {
    "lib/alpha.rb" => "# alpha\n",
    "lib/alpha/alpha.so" => "unlisted, but under a require path\n",
    "vendor/libalpha.so" => "listed, outside the require paths\n",
    "test/fixtures/broken.so" => "a fixture no install holds\n",
    "README.md" => "# Alpha\n",
  }.freeze

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Writes the gem alpha into +folder+, its gemspec listing +files+. Each
  # file is written byte for byte, as a package reads it: written as
  # text, a line's end would become two bytes on Windows.
  def write(folder, files:, require_paths: ["lib"])
    FILES.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(folder, path)))
      File.binwrite(File.join(folder, path), content)
    end
    File.write(File.join(folder, "alpha.gemspec"), "Gem::Specification.new do |spec|\n  spec.name = \"alpha\"\n  spec.version = \"1.0\"\n" \
      "  spec.summary = \"alpha\"\n  spec.authors = [\"Fledge\"]\n  spec.files = #{files.inspect}\n" \
      "  spec.require_paths = #{require_paths.inspect}\nend\n")
    folder
  end

  def git_package(files:, require_paths: ["lib"], checkout: write(File.join(@dir, "checkout"), files:, require_paths:), **)
    gem = Fledge::GitGem.new(name: "alpha", version: "1.0", uri: "https://example.com/alpha.git", revision: "a" * 40,
      glob: "{,*,*/*}.gemspec", ref: nil, submodules: false)
    Fledge::GitPackage.new(gem, checkout, **)
  end

  def path_package(files:, require_paths: ["lib"], **)
    folder = write(File.join(@dir, "alpha"), files:, require_paths:)
    Fledge::PathPackage.new(Fledge::PathGem.new(name: "alpha", version: "1.0", folder:, app_path: "vendor/cache/alpha",
      glob: "{,*,*/*}.gemspec", inside: false), **)
  end

  def test_a_git_gems_files_ship_with_the_modes_the_disk_records
    checkout = write(File.join(@dir, "checkout"), files: ["lib/alpha.rb"], require_paths: ["lib"])
    FakeRepo.git(checkout, "init", "--quiet")
    FakeRepo.git(checkout, "add", ".")
    FakeRepo.git(checkout, "update-index", "--chmod=+x", "lib/alpha.rb")
    package = git_package(files: ["lib/alpha.rb"], checkout:, disk: Fledge::Disk::FromGit.new)

    assert_equal 0o755, package.entries("gems").find { |entry| entry.path.end_with?("lib/alpha.rb") }.mode
  end

  def test_a_git_gem_is_judged_by_its_listed_files_and_its_require_paths
    package = git_package(files: ["lib/alpha.rb", "vendor/libalpha.so", "README.md"])

    assert_equal ["README.md", "lib/alpha.rb", "lib/alpha/alpha.so", "vendor/libalpha.so"], package.gem_files.keys.sort
    assert_equal FILES.fetch("vendor/libalpha.so"), package.gem_files.fetch("vendor/libalpha.so")
    assert_includes package.contents.keys, "test/fixtures/broken.so"
  end

  # A gemspec that lists no files says nothing of what the gem holds, so
  # the whole folder is judged; so is a gem whose require path is its
  # folder, since Ruby can load any file in it.
  def test_a_git_gem_that_lists_nothing_or_requires_from_its_top_is_judged_whole
    assert_equal git_package(files: []).contents.keys.sort, git_package(files: []).gem_files.keys.sort
    FileUtils.rm_rf(File.join(@dir, "checkout"))
    top = git_package(files: ["lib/alpha.rb"], require_paths: ["."])
    assert_includes top.gem_files.keys, "test/fixtures/broken.so"
  end

  def test_a_path_gem_is_judged_by_its_listed_files_and_its_require_paths
    package = path_package(files: ["lib/alpha.rb", "vendor/libalpha.so"])

    assert_equal ["lib/alpha.rb", "lib/alpha/alpha.so", "vendor/libalpha.so"], package.gem_files.keys.sort
  end

  # What a compiled file of a git or path gem may load from its folder
  # beyond its gem files (Fledge::Linkage#read, +beside+): every file
  # the folder ships, by path, without git's files, and without reading
  # one.
  def test_a_git_or_path_gems_folder_files_are_every_file_it_ships_but_gits
    package = path_package(files: ["lib/alpha.rb"])
    FileUtils.mkdir_p(File.join(@dir, "alpha", ".git"))
    File.write(File.join(@dir, "alpha", ".git", "HEAD"), "ref: refs/heads/trunk\n")

    files = package.folder_files
    assert_equal FILES.fetch("test/fixtures/broken.so"), files.fetch("test/fixtures/broken.so").call
    assert_includes files.keys, "lib/alpha/alpha.so"
    refute(files.keys.any? { |path| path.start_with?(".git/") })
    assert_equal package.folder_files.keys.sort, git_package(files: ["lib/alpha.rb"]).folder_files.keys.sort
  end

  # The app carries a link, not the file it points to, so a link to a file
  # outside the folder provides nothing for a compiled file to load.
  def test_a_link_to_a_file_outside_the_folder_is_not_one_the_folder_ships
    package = path_package(files: ["lib/alpha.rb"])
    outside = File.join(@dir, "libelsewhere.so")
    File.write(outside, "outside the folder\n")
    File.symlink(outside, File.join(@dir, "alpha", "vendor/libelsewhere.so"))
    File.symlink("libalpha.so", File.join(@dir, "alpha", "vendor/libalpha.so.1"))

    files = package.folder_files

    assert_includes files.keys, "vendor/libalpha.so.1"
    refute_includes files.keys, "vendor/libelsewhere.so"
  end

  def test_a_server_gem_is_judged_by_its_whole_package
    gem = FakeGem.build(@dir, "alpha", "1.0", files: { "lib/alpha.rb" => "# alpha\n" })
    package = Fledge::GemPackage.new(gem.path)

    assert_equal package.contents, package.gem_files
  end

  # Under bundle exec a git or path gem's Ruby can read any file of its
  # folder, listed or not, so an app ships every one, a test's fixture
  # too, with the gemspec Bundler finds the gem by; only a CMake build
  # tree, which no gem loads from, stays out, but for a file the gem holds.
  def test_a_checked_out_or_path_gem_ships_its_folder_but_a_build_tree
    shipped = %w[
      README.md
      alpha.gemspec
      lib
      lib/alpha
      lib/alpha.rb
      lib/alpha/alpha.so
      test
      test/fixtures
      test/fixtures/broken.so
      vendor
      vendor/build
      vendor/build/CMakeCache.txt
      vendor/libalpha.so
]
    git = git_package(files: ["lib/alpha.rb", "vendor/libalpha.so", "vendor/build/CMakeCache.txt"])
    path = path_package(files: ["lib/alpha.rb", "vendor/libalpha.so", "vendor/build/CMakeCache.txt"])
    [File.join(@dir, "checkout"), File.join(@dir, "alpha")].each do |folder|
      FileUtils.mkdir_p(File.join(folder, "vendor/build"))
      File.write(File.join(folder, "vendor/build/CMakeCache.txt"), "CMAKE_HOME_DIRECTORY:INTERNAL=/vendor\n")
      File.write(File.join(folder, "vendor/build/libalpha.so"), "a copy the build left\n")
    end

    assert_equal shipped, git.entries("gems").map { |entry| entry.path.delete_prefix(git.installed_path("gems")).delete_prefix("/") }.reject(&:empty?).sort
    assert_equal shipped, path.app_entries([]).map { |entry| entry.path.delete_prefix("app/vendor/cache/alpha").delete_prefix("/") }.reject(&:empty?).sort
  end

  # A git or path gem's compiled file loads one copy of a library, the
  # one its run path leads to (Fledge::Linkage::GemBinaries#libraries); a copy of the
  # same name elsewhere in the folder, as a dependency's build left beside
  # what it installed, and a link to that copy, are never loaded, and
  # stay out. A copy the gem holds stays in.
  def test_the_copies_of_a_loaded_library_are_the_files_of_its_names_elsewhere
    package = path_package(files: ["lib/alpha.rb", "vendor/libx.so.1"])
    folder = File.join(@dir, "alpha")
    FileUtils.mkdir_p(File.join(folder, "tmp/installdir/lib"))
    FileUtils.mkdir_p(File.join(folder, "tmp/x/.libs"))
    File.binwrite(File.join(folder, "tmp/installdir/lib/libx.so.1.0"), "the library")
    File.symlink("libx.so.1.0", File.join(folder, "tmp/installdir/lib/libx.so.1"))
    File.binwrite(File.join(folder, "tmp/x/.libs/libx.so.1.0"), "a copy")
    File.symlink("libx.so.1.0", File.join(folder, "tmp/x/.libs/libx.so.1"))
    File.symlink("libx.so.1", File.join(folder, "tmp/x/.libs/libx.so"))
    File.binwrite(File.join(folder, "vendor/libx.so.1"), "listed")

    assert_equal %w[tmp/x/.libs/libx.so tmp/x/.libs/libx.so.1 tmp/x/.libs/libx.so.1.0], package.copies(["tmp/installdir/lib/libx.so.1"])
    assert_empty package.copies([])
  end

  # A gem that lists no files says nothing of what it holds, so its whole
  # folder ships, as the linkage check judges it.
  def test_a_path_gem_that_lists_nothing_ships_its_whole_folder
    package = path_package(files: [])

    assert_includes package.app_entries([]).map(&:path), "app/vendor/cache/alpha/test/fixtures/broken.so"
  end

  # The gemspec is what says which ignored file the gem has: one that
  # lists no files, or whose require path is its folder, would name the
  # developer's .env with the rest.
  def test_a_path_gem_leaves_out_what_git_ignores_and_its_gemspec_does_not_name
    left_out = -> (path) { { "README.md" => "README.md", "lib/alpha/alpha.so" => "lib/alpha", "vendor/libalpha.so" => "vendor", "test/fixtures/broken.so" => "test", "alpha.gemspec" => "alpha.gemspec" }[path] }
    shipped = lambda do |**gem|
      Bundler.clear_gemspec_cache
      package = path_package(left_out:, **gem)
      [package.ignored_names, package.app_entries([]).select { |entry| entry.type == :file }.map { |entry| entry.path.delete_prefix("app/vendor/cache/alpha/") }]
    end

    assert_equal [%w[README.md test/], %w[alpha.gemspec lib/alpha.rb lib/alpha/alpha.so vendor/libalpha.so]], shipped.call(files: %w[lib/alpha.rb vendor/libalpha.so])
    assert_equal [%w[README.md test/ vendor/], %w[alpha.gemspec lib/alpha.rb lib/alpha/alpha.so]], shipped.call(files: [])
    assert_equal [%w[README.md lib/alpha/ test/ vendor/], %w[alpha.gemspec lib/alpha.rb]], shipped.call(files: ["lib/alpha.rb"], require_paths: ["."])
  end

  # A gem inside the project ships what its project's rules let ship, so
  # a file they leave out is not read: not for the check of the gem's
  # libraries, and not to clean it.
  def test_a_path_gem_inside_the_project_reads_no_file_the_project_leaves_out
    folder = write(File.join(@dir, "alpha"), files: [])
    reads = []
    files = Fledge::GemFolder.new(folder)
    files.define_singleton_method(:read) { |path| super(path).tap { reads << path } }
    left_out = -> (path) { "lib/alpha" if path.start_with?("lib/alpha/") }
    gem = Fledge::PathGem.new(name: "alpha", version: "1.0", folder:, app_path: "gems/alpha", glob: "{,*,*/*}.gemspec", inside: true)
    package = Fledge::PathPackage.new(gem, left_out:, files:)

    assert_equal %w[lib/alpha.rb], package.gem_files.keys
    assert_equal %w[lib/alpha.rb], package.compiled_files { |head| head.start_with?("# alpha") }.keys
    assert_equal %w[lib/alpha.rb], reads.uniq
  end

  # A compiled file of the gem loads a library by the name it gives, and the
  # app carries the file the name leads to, through each link on the way.
  def test_the_library_entries_of_a_folder_are_the_files_asked_for_and_what_their_links_lead_to
    folder = File.join(@dir, "folder")
    FileUtils.mkdir_p(File.join(folder, "tmp/lib"))
    File.binwrite(File.join(folder, "tmp/lib/libx.so.1.2.3"), "the library")
    File.symlink("libx.so.1.2.3", File.join(folder, "tmp/lib/libx.so.1.2"))
    File.symlink("libx.so.1.2", File.join(folder, "tmp/lib/libx.so.1"))
    File.symlink("libx.so.1", File.join(folder, "tmp/lib/libx.so"))
    File.binwrite(File.join(folder, "tmp/lib/libother.so.1"), "another")

    entries = Fledge::GemFiles.library_entries(Fledge::GemFolder.new(folder), ["tmp/lib/libx.so.1"])

    assert_equal %w[tmp tmp/lib tmp/lib/libx.so.1 tmp/lib/libx.so.1.2 tmp/lib/libx.so.1.2.3], entries.map(&:path)
    assert_equal [:symlink, "libx.so.1.2"], entries.find { |entry| entry.path == "tmp/lib/libx.so.1" }.then { |entry| [entry.type, entry.link] }
    assert_equal "the library", entries.last.content
  end

  # The app carries only the folder's files: a link that leads out of the
  # folder adds the link and nothing else, and a ring of links ends.
  def test_a_link_out_of_the_folder_or_in_a_ring_adds_nothing_beyond_the_links
    folder = File.join(@dir, "folder")
    FileUtils.mkdir_p(File.join(folder, "tmp/lib"))
    File.symlink("../../../outside.so", File.join(folder, "tmp/lib/libout.so.1"))
    File.symlink("/usr/lib/libabsolute.so", File.join(folder, "tmp/lib/libabsolute.so.1"))
    File.symlink("b", File.join(folder, "tmp/lib/a"))
    File.symlink("a", File.join(folder, "tmp/lib/b"))

    entries = Fledge::GemFiles.library_entries(Fledge::GemFolder.new(folder), %w[tmp/lib/libout.so.1 tmp/lib/libabsolute.so.1 tmp/lib/a])

    assert_equal %w[tmp tmp/lib tmp/lib/a tmp/lib/b tmp/lib/libabsolute.so.1 tmp/lib/libout.so.1], entries.map(&:path)
  end

  def test_a_checked_out_or_path_gem_gives_the_library_entries_of_its_own_folder
    paths = ["vendor/libalpha.so"]

    [git_package(files: []), path_package(files: [])].each do |package|
      assert_equal %w[vendor vendor/libalpha.so], package.library_entries(paths).map(&:path)
    end
  end

  # A git gem builds in a copy of the whole checkout, as Bundler keeps it,
  # since its build may need the repository's other files; git's own are
  # left out.
  def test_a_checked_out_gems_copy_holds_its_whole_checkout_but_git
    checkout = File.join(@dir, "repository")
    write(File.join(checkout, "gems/alpha"), files: ["lib/alpha.rb"])
    FileUtils.mkdir_p(File.join(checkout, ".git"))
    File.write(File.join(checkout, ".git/HEAD"), "ref: refs/heads/trunk\n")
    File.write(File.join(checkout, "shared.h"), "// shared\n")
    gem = Fledge::GitGem.new(name: "alpha", version: "1.0", uri: "https://example.com/alpha.git", revision: "a" * 40,
      glob: "gems/*/*.gemspec", ref: nil, submodules: false)

    copy = Fledge::GitPackage.new(gem, checkout).copy_to(File.join(@dir, "copy"))

    assert_equal "// shared\n", File.read(File.join(copy, "shared.h"))
    assert_path_exists File.join(copy, "gems/alpha/lib/alpha.rb")
    refute_path_exists File.join(copy, ".git")
  end

  def test_a_library_asked_for_that_the_folder_does_not_hold_is_left_out
    assert_empty Fledge::GemFiles.library_entries(Fledge::GemFolder.new(@dir), ["tmp/lib/libgone.so.1"])
  end

  # A checked out or path gem's files are where they are, in the folder
  # its gemspec is in, and nothing is written where another gem unpacks.
  def test_a_checked_out_or_path_gems_files_are_in_its_gemspecs_folder
    into = File.join(@dir, "into")
    nested = write(File.join(@dir, "monorepo", "alpha"), files: [])
    gem = Fledge::PathGem.new(name: "alpha", version: "1.0", folder: File.join(@dir, "monorepo"), app_path: "vendor/cache/monorepo",
      glob: "{,*,*/*}.gemspec", inside: false)

    found = [git_package(files: []), path_package(files: []), Fledge::PathPackage.new(gem)].map { |package| package.on_disk(into) }

    assert_equal [File.join(@dir, "checkout"), File.join(@dir, "alpha"), nested].map { |folder| File.realpath(folder) }, found.map { |folder| File.realpath(folder) }
    refute_path_exists into
  end
end
