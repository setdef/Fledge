# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/gems"

# What ships of a gem's folder after Fledge::NativeBuild built it: what
# RubyGems would leave there, and what of it the checks read. A gem's real
# package, and its folder as a build left it, written here; nothing is
# compiled.
class NativeBuildBuiltFilesTest < Minitest::Test
  FILES = {
    "lib/greet.rb" => "require 'ffi'\n",
    "ext/Rakefile" => "task :default\n",
    "ext/aarch64-darwin/libgreet.bundle" => "the author's own build",
    "LICENSE" => "greet is MIT\n",
  }.freeze

  def setup
    @dir = Dir.mktmpdir
    @package = Fledge::GemPackage.new(FakeGem.build(@dir, "greet", "1.0.0", files: FILES, extensions: ["ext/Rakefile"]).path)
    @gem_dir = File.join(@dir, "gems", "greet-1.0.0")
    FILES.each { |path, content| write(path, content) }
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # sqlite3's build leaves SQLite's shell, which a Windows disk doesn't keep as
  # a file that can be started.
  def test_a_program_for_linux_is_executable_and_a_text_or_a_folder_is_as_it_was
    entries = [Fledge::Entry.file("bin/sqlite3", Binaries.elf), Fledge::Entry.file("lib/greet.rb", "require 'ffi'\n"), Fledge::Entry.directory("lib")]

    assert_equal [0o755, 0o644, 0o755], Fledge::NativeBuild::BuiltFiles.executable(entries).map(&:mode)
  end

  def write(path, content)
    FileUtils.mkdir_p(File.dirname(File.join(@gem_dir, path)))
    File.binwrite(File.join(@gem_dir, path), content)
  end

  def built
    Fledge::NativeBuild::BuiltFiles.of(@package, @gem_dir).to_h { |entry| [entry.path, (entry.type == :symlink) ? "-> #{entry.link}" : entry.content] }
  end

  # RubyGems leaves a gem's folder as its build left it, so under bundle
  # exec a gem's Ruby may read any of it by its path: a library ffi-compiler
  # leaves in ext/ARCH-OS (scrypt, llhttp-ffi), or data an extconf.rb
  # writes beside the gem's root.
  def test_everything_the_build_left_in_the_gems_folder_ships_at_its_path
    write("lib/greet/greet.so", "an extension")
    write("ext/x86_64-linux/libgreet.so", "a library for ffi")
    write("ext/greet/extconf.h", "#define HAVE_GREET 1\n")
    write("data/table.txt", "generated data")
    write("ext/librdkafka.so.1", "a versioned library")
    File.symlink("librdkafka.so.1", File.join(@gem_dir, "ext/librdkafka.so"))
    write("vendor/submodule/.git", "gitdir: ../../.git/modules/submodule\n")

    assert_equal({
      "data/table.txt" => "generated data",
      "ext/greet/extconf.h" => "#define HAVE_GREET 1\n",
      "ext/librdkafka.so" => "-> librdkafka.so.1",
      "ext/librdkafka.so.1" => "a versioned library",
      "ext/x86_64-linux/libgreet.so" => "a library for ffi",
      "lib/greet/greet.so" => "an extension",
    }, built.sort.to_h)
  end

  # A build writes files for its own use that no app loads, and many hold
  # the folders of the computer that built the gem: mkmf's Makefile and
  # log, RubyGems' log, an autotools build's log and status script, and
  # the objects and static archives a link reads. None of them ships,
  # wherever the build left them, though a file of the package's own with
  # one of these names is the gem's.
  def test_no_file_a_build_writes_for_itself_ships
    files = %w[Makefile mkmf.log gem_make.out config.log config.status greet.o libgreet.a].flat_map { |name| [name, "ext/deep/er/#{name}"] }
    files.each { |path| write(path, "/home/builder") }
    write("ext/Makefile.in", "a template")
    write("data/hello.ao", "data")
    write("data/GNUMakefile", "data")

    assert_equal({ "data/GNUMakefile" => "data", "data/hello.ao" => "data", "ext/Makefile.in" => "a template" }, built.sort.to_h)
    assert_empty Fledge::NativeBuild::BuiltFiles.of(@package, @gem_dir, whole: true).map(&:path) & files
  end

  # dsymutil, which a runtime's Makefile runs after a link on a Mac and for
  # iOS, writes a folder of debug symbols beside the library. Only a
  # debugger reads it, so none of it ships, the Info.plist included,
  # though a .dSYM folder the gem's package holds is the gem's.
  def test_nothing_the_build_made_for_a_debugger_ships
    ["lib/greet/greet.bundle.dSYM", "ext/greet/greet.bundle.dSYM", "greet.dSYM"].each do |folder|
      write("#{folder}/Contents/Info.plist", "a property list")
      write("#{folder}/Contents/Resources/DWARF/greet.bundle", "debug symbols")
      write("#{folder}/Contents/Resources/Relocations/aarch64/greet.bundle.yml", "relocations of /home/builder")
    end
    write("data/notes.dSYM.txt", "data")
    entries = Fledge::NativeBuild::BuiltFiles.of(@package, @gem_dir)
    # A file of debug symbols bears its library's name, and is not one.
    assert_equal 1, Fledge::NativeBuild::Skipped.warnings("greet 1.0.0", ["ext/Rakefile"], entries).size

    assert_equal({ "data/notes.dSYM.txt" => "data" }, built)
    assert_equal ["data/notes.dSYM.txt"], Fledge::NativeBuild::BuiltFiles.of(@package, @gem_dir, whole: true).map(&:path)
  end

  # The linkage and floors checks read what Ruby may load of it: every
  # file in the require paths, and each shared library elsewhere, which
  # ffi_lib, Fiddle.dlopen, and require open by path. A program or an
  # object a build tree leaves is never loaded, and a program linked on a
  # newer glibc than the floor needs that glibc's __libc_start_main.
  def test_the_checks_read_the_require_paths_and_the_shared_libraries_of_what_the_build_left
    write("lib/greet/greet.so", "an extension")
    write("lib/greet/table.txt", "data in a require path")
    write("ext/x86_64-linux/libgreet.so", "a library for ffi")
    write("ext/x86_64-linux/greet/greet.o", "an object")
    write("ports/bin/xmllint", "a build tree's program")
    write("ext/librdkafka.so.1", "a versioned library")
    write("ext/greet.dylib", "a Mac library")
    write("ext/greet.dll", "a Windows library")
    entries = Fledge::NativeBuild::BuiltFiles.of(@package, @gem_dir)

    loaded = Fledge::NativeBuild::BuiltFiles.loaded(entries, @package.spec.require_paths)

    assert_equal [
      "ext/greet.dll",
      "ext/greet.dylib",
      "ext/librdkafka.so.1",
      "ext/x86_64-linux/libgreet.so",
      "lib/greet/greet.so",
      "lib/greet/table.txt",
], loaded.map(&:path).sort
  end

  # A build that leaves its tree in the gem's folder installs the
  # extension from there into a require path, as Lota's CMake build
  # installs ext/lota/build/lib/lota/native.bundle into lib/lota: Ruby
  # loads the installed copy, whose run paths are relative to where it is
  # installed, and the copy left in the build tree, byte for byte the same,
  # is never loaded. A different library outside the require paths still
  # may be, by ffi.
  def test_a_build_trees_copy_of_a_library_it_installed_in_a_require_path_is_not_read
    write("lib/greet/greet.bundle", "the extension")
    write("ext/greet/build/lib/greet/greet.bundle", "the extension")
    write("ext/x86_64-linux/libgreet.so", "a library for ffi")
    entries = Fledge::NativeBuild::BuiltFiles.of(@package, @gem_dir)

    assert_equal ["ext/x86_64-linux/libgreet.so", "lib/greet/greet.bundle"],
      Fledge::NativeBuild::BuiltFiles.loaded(entries, ["lib"]).map(&:path).sort
  end

  # A gem's CMake build leaves its tree in the gem's folder, as Lota's
  # leaves ext/lota/build, with the sources and objects of what it
  # compiled: no gem loads any of it but a library, so the rest is not the
  # gem's, and is never read; the library the build installed in a
  # require path is the gem's from there. A path gem inside the project
  # keeps it all, as the project ships every file it holds.
  def test_of_a_cmake_build_tree_only_a_library_ruby_may_load_is_the_gems
    write("lib/greet/greet.so", "the extension")
    write("ext/greet/build/CMakeCache.txt", "CMAKE_HOME_DIRECTORY:INTERNAL=/build\n")
    write("ext/greet/build/lib/greet/greet.so", "the extension")
    write("ext/greet/build/deps/libhelper.so.1", "a library for ffi")
    write("ext/greet/build/CMakeFiles/greet.dir/depend.make", "a dependency list")
    File.chmod(0o000, File.join(@gem_dir, "ext/greet/build/CMakeFiles/greet.dir/depend.make")) unless Gem.win_platform?

    assert_equal ["ext/greet/build/deps/libhelper.so.1", "lib/greet/greet.so"], built.keys.sort
    FileUtils.chmod_R(0o755, @gem_dir)
    assert_includes Fledge::NativeBuild::BuiltFiles.of(@package, @gem_dir, whole: true).map(&:path), "ext/greet/build/CMakeCache.txt"
  ensure
    FileUtils.chmod_R(0o755, @gem_dir)
  end

  # A path gem builds in a copy of its folder, with the gemspec evaluated
  # (Fledge::PathPackage#copy_to), files the gemspec does not list
  # included, such as a submodule's sources, and git's files and a
  # build's output folder left out: of the copy, only what the build
  # wrote is the build's, and the gemspec is Fledge's. A link the folder
  # holds is the developer's too, even one into a submodule that was never
  # checked out, as a link in Lota's repository leads.
  def test_of_a_path_gems_copy_only_what_its_build_wrote_ships
    source = File.join(@dir, "greeter")
    files = {
"lib/greeter.rb" => "",
"ext/greeter/extconf.rb" => "",
"LICENSE" => "MIT\n",
"vendor/engine/engine.h" => "unlisted\n",
".git/HEAD" => "ref: refs/heads/trunk\n",
"dist/old.tar.gz" => "an earlier build's",
}
    Fledge::CacheTag.make_folder(File.join(source, "dist"))
    files.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(source, path)))
      File.write(File.join(source, path), content)
    end
    File.symlink("../fixtures/game/product.env", File.join(source, "vendor/product.env"))
    File.write(File.join(source, "greeter.gemspec"), "Gem::Specification.new { |s| s.name = 'greeter'; s.version = '1.0'; s.summary = 'x'; " \
      "s.authors = ['x']; s.files = ['lib/greeter.rb', 'ext/greeter/extconf.rb', 'LICENSE', 'greeter.gemspec'] }\n")
    package = Fledge::PathPackage.new(Fledge::PathGem.new(name: "greeter", version: "1.0", folder: source, app_path: "vendor/cache/greeter",
      glob: "{,*,*/*}.gemspec", inside: false))
    copy = package.copy_to(File.join(@dir, "copy"))
    FileUtils.mkdir_p(File.join(copy, "data"))
    File.write(File.join(copy, "data/table.txt"), "from the build")
    File.symlink("table.txt", File.join(copy, "data/latest.txt"))

    assert_equal "unlisted\n", File.read(File.join(copy, "vendor/engine/engine.h"))
    assert_equal "../fixtures/game/product.env", File.readlink(File.join(copy, "vendor/product.env"))
    refute_path_exists File.join(copy, ".git")
    refute_path_exists File.join(copy, "dist")
    assert_equal ["data/latest.txt", "data/table.txt"], Fledge::NativeBuild::BuiltFiles.of(package, copy).map(&:path).sort
  end

  # The compiled gem holds all of it, and the linkage check, which reads
  # its gem files, reads only what Ruby may load.
  def test_a_compiled_gem_holds_what_the_build_left_and_gives_the_linkage_check_what_ruby_loads
    write("ports/bin/xmllint", "a build tree's program")
    write("ext/x86_64-linux/libgreet.so", "a library for ffi")
    compiled = Fledge::CompiledGem.new(package: @package, built: Fledge::NativeBuild::BuiltFiles.of(@package, @gem_dir),
      extensions: [], extension_dir: "extensions/x86_64-linux/4.1.0/greet-1.0.0", build_args: [], problems: [])

    assert_equal ["a build tree's program", "a library for ffi"], compiled.contents.values_at("ports/bin/xmllint", "ext/x86_64-linux/libgreet.so")
    assert_equal [nil, "a library for ffi"], compiled.gem_files.values_at("ports/bin/xmllint", "ext/x86_64-linux/libgreet.so")
    assert_equal [true, false], ["lib/greet.rb", "ports/bin/xmllint"].map { |path| compiled.holds?(path, Fledge::GemFolder.new(@gem_dir)) }
  end

  # The options a gem's extension was built with are what extconf.rb got.
  def test_a_compiled_gem_keeps_the_options_its_extension_was_built_with
    compiled = Fledge::CompiledGem.new(package: @package, built: [], extensions: [], extension_dir: "extensions/x", build_args: %w[--with-xml], problems: [])

    assert_equal %w[--with-xml], compiled.build_args
  end

  # llhttp-ffi 0.5.1 packs a library its author built on a Mac at the
  # path its build writes on Apple silicon: it ships as the package
  # holds it unless the build wrote over it.
  def test_a_library_the_package_holds_ships_from_the_build_only_when_the_build_changed_it
    assert_empty built

    write("ext/aarch64-darwin/libgreet.bundle", "built here")

    assert_equal({ "ext/aarch64-darwin/libgreet.bundle" => "built here" }, built)
  end
end
