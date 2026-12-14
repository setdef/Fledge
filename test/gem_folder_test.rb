# frozen_string_literal: true

require_relative "test_helper"

# A git or path gem's folder as a build sees it: one walk, which never
# enters git's own folder, and each file's bytes read once.
class GemFolderTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    write("lib/alpha.rb", "# alpha\n")
    write("vendor/engine/.git", "gitdir: ../../.git/modules/engine\n")
    write("vendor/engine/engine.h", "// engine\n")
    write(".git/HEAD", "ref: refs/heads/trunk\n")
    File.symlink("alpha.rb", File.join(@dir, "lib/latest.rb"))
  end

  def teardown
    FileUtils.chmod_R(0o755, @dir)
    FileUtils.rm_rf(@dir)
  end

  def write(path, content)
    FileUtils.mkdir_p(File.dirname(File.join(@dir, path)))
    File.binwrite(File.join(@dir, path), content)
  end

  def test_the_folder_holds_its_files_and_links_without_gits
    folder = Fledge::GemFolder.new(@dir)

    assert_equal ["lib/alpha.rb", "lib/latest.rb", "vendor/engine/engine.h"], folder.paths
    assert_equal ["lib/alpha.rb", "vendor/engine/engine.h"], folder.files
    assert_equal ["alpha.rb", nil], [folder.link("lib/latest.rb"), folder.link("lib/alpha.rb")]
  end

  # A folder the project never ships, such as the one its builds go to,
  # holds files the app doesn't have: the walk leaves them out, so that
  # nothing asks for them, with what is below them.
  def test_the_walk_leaves_out_what_its_owner_does_not_want
    write("dist/App/app/lib/alpha.so", "an earlier build")
    write("vendor/engine/dist/x.so", "a file below a folder in a folder")

    folder = Fledge::GemFolder.new(@dir, leave_out: -> (path) { %w[dist vendor/engine].include?(path) })

    assert_equal ["lib/alpha.rb", "lib/latest.rb"], folder.paths
    assert_equal ["lib/alpha.rb"], folder.files
  end

  def test_the_compiled_files_are_those_whose_first_bytes_say_so_that_are_not_left_out
    write("lib/alpha.so", "\x7FELF....")
    write("lib/ignored.so", "\x7FELF....")
    write("lib/not.so", "text")
    folder = Fledge::GemFolder.new(@dir)

    assert_equal ["lib/alpha.so"], folder.compiled_files(-> (path) { path == "lib/ignored.so" }) { |head| head.start_with?("\x7FELF") }
  end

  # What a build wrote into a copy is told without reading a file: one
  # the copy holds at the folder's size and time, or a link that leads
  # where the folder's does, was not written since the copy was made.
  def test_a_copys_file_is_the_same_until_something_writes_it
    copy_dir = File.join(@dir, "..", "#{File.basename(@dir)}-copy")
    folder = Fledge::GemFolder.new(@dir)
    folder.copy_to(copy_dir)
    File.binwrite(File.join(copy_dir, "vendor/engine/engine.h"), "// rewritten\n")
    File.binwrite(File.join(copy_dir, "lib/new.rb"), "")
    File.symlink("new.rb", File.join(copy_dir, "lib/newest.rb"))

    copy = Fledge::GemFolder.new(copy_dir)

    assert_equal ["lib/alpha.rb", "lib/latest.rb"], copy.paths.select { |path| folder.same?(path, copy) }
    File.delete(File.join(copy_dir, "lib/latest.rb"))
    File.symlink("new.rb", File.join(copy_dir, "lib/latest.rb"))
    refute folder.same?("lib/latest.rb", Fledge::GemFolder.new(copy_dir))
  ensure
    FileUtils.rm_rf(copy_dir)
  end

  # A repository's .git holds every revision. The walk never lists it, so a
  # .git no one may read is no obstacle (on a system whose folders' modes
  # keep their owner out).
  def test_the_walk_never_enters_gits_folder
    File.chmod(0o000, File.join(@dir, ".git"))

    assert_equal 3, Fledge::GemFolder.new(@dir).paths.size
  end

  # Under bundle exec no gem's Ruby reads its own vendor/bundle, .bundle, or
  # vendor/cache, any more than a project's does, so the folder leaves out
  # what App::NEVER_SHIPPED names at its top. A folder of the same name
  # deeper in is the gem's own.
  def test_the_folder_leaves_out_what_a_project_never_ships
    write(".bundle/config", "---\nBUNDLE_PATH: vendor/bundle\n")
    write("vendor/bundle/ruby/4.0.0/gems/rake-13/lib/rake.rb", "")
    write("vendor/cache/rake-13.gem", "")
    write("lib/vendor/cache/data.txt", "")

    folder = Fledge::GemFolder.new(@dir)

    assert_equal ["lib/alpha.rb", "lib/latest.rb", "lib/vendor/cache/data.txt", "vendor/engine/engine.h"], folder.paths
    copy = folder.copy_to("#{@dir}-copy")
    assert_equal folder.paths, Fledge::GemFolder.new(copy).paths
  ensure
    FileUtils.rm_rf("#{@dir}-copy")
  end

  def test_a_files_bytes_are_read_once
    folder = Fledge::GemFolder.new(@dir)
    assert_equal "# alpha\n", folder.read("lib/alpha.rb")

    write("lib/alpha.rb", "changed since\n")

    assert_equal "# alpha\n", folder.read("lib/alpha.rb")
    assert_equal "# alpha\n", folder.entries(["lib/alpha.rb"]).last.content
  end

  # A build compiles a gem in a copy of its folder, which holds no git
  # files and no folder a build's output tag marks, and keeps each file's
  # time, so that what the build changed is told by its time.
  def test_a_copy_holds_the_folder_less_git_and_tagged_output_with_its_times
    Fledge::CacheTag.make_folder(File.join(@dir, "dist"))
    write("dist/old.tar.gz", "an earlier build's")
    File.utime(Time.at(1_000_000_000), Time.at(1_000_000_000), File.join(@dir, "lib/alpha.rb"))

    copy = Fledge::GemFolder.new(@dir).copy_to(File.join(@dir, "..", "#{File.basename(@dir)}-copy"))

    assert_equal ["lib", "lib/alpha.rb", "lib/latest.rb", "vendor", "vendor/engine", "vendor/engine/engine.h"],
      Dir.glob("**/*", File::FNM_DOTMATCH, base: copy).reject { |path| File.basename(path) == "." }.sort
    assert_equal "alpha.rb", File.readlink(File.join(copy, "lib/latest.rb"))
    assert_equal Time.at(1_000_000_000), File.mtime(File.join(copy, "lib/alpha.rb"))
  ensure
    FileUtils.rm_rf(copy) if copy
  end

  # A folder that holds CMakeCache.txt is a CMake build tree, which CMake
  # refuses to configure again anywhere else ("The current CMakeCache.txt
  # directory ... is different than the directory ... where CMakeCache.txt
  # was created"), so a build's copy leaves it out, and its build makes
  # its own, as gem install's would.
  def test_a_cmake_build_tree_is_known_and_left_out_of_a_copy
    write("ext/alpha/build/CMakeCache.txt", "CMAKE_HOME_DIRECTORY:INTERNAL=/elsewhere\n")
    write("ext/alpha/build/CMakeFiles/alpha.o", "an object")
    write("ext/alpha/CMakeLists.txt", "project(alpha)\n")
    write("target/CACHEDIR.TAG", Fledge::CacheTag::CONTENT)
    write("notes/CACHEDIR.TAG", "not a tag\n")
    folder = Fledge::GemFolder.new(@dir)

    assert_equal [true, true, false, false], ["ext/alpha/build", "ext/alpha/build/CMakeFiles/alpha.o", "ext/alpha/CMakeLists.txt", "ext/alpha/buildx"]
      .map { |path| folder.build_tree?(path) }
    assert_equal [true, false], ["target/debug/libalpha.so", "notes/CACHEDIR.TAG"].map { |path| folder.build_tree?(path) }

    copy = folder.copy_to(File.join(@dir, "..", "#{File.basename(@dir)}-copy"))

    assert_path_exists File.join(copy, "ext/alpha/CMakeLists.txt")
    refute_path_exists File.join(copy, "ext/alpha/build")
  ensure
    FileUtils.rm_rf(copy) if copy
  end

  def test_a_link_to_a_file_outside_the_folder_is_not_loadable_from_it
    outside = File.join(@dir, "..", "#{File.basename(@dir)}-outside.so")
    File.binwrite(outside, "outside")
    File.symlink(outside, File.join(@dir, "lib/outside.so"))

    loadable = Fledge::GemFolder.new(@dir).loadable

    assert_equal ["lib/alpha.rb", "lib/latest.rb", "vendor/engine/engine.h"], loadable.keys
    assert_equal "# alpha\n", loadable.fetch("lib/latest.rb").call
  ensure
    FileUtils.rm_f(outside)
  end
end
