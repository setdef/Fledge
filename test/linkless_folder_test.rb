# frozen_string_literal: true

require_relative "test_helper"

# The files of an app folder as a package that can't hold a link holds them.
class LinklessFolderTest < Minitest::Test
  # Writes +files+, each a content or, after "->", a link's target.
  def app(dir, files)
    skip "a Windows app holds no symbolic link" if Gem.win_platform?

    root = File.join(dir, "app")
    files.each do |path, content|
      full = File.join(root, path)
      FileUtils.mkdir_p(File.dirname(full))
      content.start_with?("->") ? File.symlink(content.delete_prefix("->"), full) : File.write(full, content)
    end
    root
  end

  def held(root)
    Fledge::Packages::LinklessFolder.new(root).files.to_h { |file| [file.path, file.read] }
  end

  def test_a_library_of_linux_is_held_under_its_own_name_with_a_linker_script
    Dir.mktmpdir do |dir|
      root = app(dir, "lib/libruby.so.4.1.0" => "ruby", "lib/libruby.so.4.1" => "->libruby.so.4.1.0", "lib/libruby.so" => "->libruby.so.4.1")

      assert_equal({ "lib/libruby.so" => "INPUT(libruby.so.4.1)\n", "lib/libruby.so.4.1" => "ruby" }, held(root))
    end
  end

  def test_a_library_of_macos_is_held_under_its_own_name_alone
    Dir.mktmpdir do |dir|
      root = app(dir, "lib/libruby.4.1.dylib" => "ruby", "lib/libruby.dylib" => "->libruby.4.1.dylib")

      assert_equal({ "lib/libruby.4.1.dylib" => "ruby" }, held(root))
    end
  end

  def test_a_link_of_the_project_or_a_gem_is_a_copy_of_the_file_or_folder_it_leads_to
    Dir.mktmpdir do |dir|
      root = app(dir, "app/data/a.txt" => "a", "app/one.txt" => "->data/a.txt", "app/copy" => "->data", "app/lib/x.so" => "->../data/a.txt")

      assert_equal({ "app/copy/a.txt" => "a", "app/data/a.txt" => "a", "app/lib/x.so" => "a", "app/one.txt" => "a" }, held(root))
    end
  end

  def test_a_link_that_cannot_be_a_copy_is_refused_and_named
    {
      "->../../outside" => "out of the app",
      "->.." => "to a folder it is in",
      "->../app" => "to a folder it is in",
      "->nothing" => "to nothing",
      "->link" => "to nothing",
    }.each do |target, where|
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "outside"), "secret")
        root = app(dir, "app/link" => target)

        error = assert_raises(Fledge::Error, target) { held(root) }

        assert_match(%r{\Aapp/link in the app is a symbolic link that leads #{where}}, error.message, target)
      end
    end
  end

  def test_two_folders_that_link_to_each_other_are_refused
    Dir.mktmpdir do |dir|
      root = app(dir, "a/b" => "->../c", "c/d" => "->../a")

      assert_match(/to a folder it is in/, assert_raises(Fledge::Error) { held(root) }.message)
    end
  end

  def test_of_several_versioned_names_the_shortest_is_the_librarys_own
    Dir.mktmpdir do |dir|
      root = app(dir, "lib/libfoo.so.1.2.3" => "foo", "lib/libfoo.so.1.2" => "->libfoo.so.1.2.3", "lib/libfoo.so.1" => "->libfoo.so.1.2",
        "lib/libfoo.so" => "->libfoo.so.1", "lib/libbar.1.2.dylib" => "bar", "lib/libbar.1.dylib" => "->libbar.1.2.dylib", "lib/libbar.dylib" => "->libbar.1.dylib")

      assert_equal({ "lib/libbar.1.dylib" => "bar", "lib/libfoo.so" => "INPUT(libfoo.so.1)\n", "lib/libfoo.so.1" => "foo" }, held(root))
    end
  end

  def test_a_librarys_names_are_each_replaced_or_left_out_by_their_path_in_the_app
    Dir.mktmpdir do |dir|
      root = app(dir, "lib/libfoo.so.1.0" => "foo", "lib/libfoo.so.1" => "->libfoo.so.1.0", "lib/libfoo.so" => "->libfoo.so.1")

      replaced = Fledge::Packages::SharedLibraries.new(root).files.transform_values { |file| file && [file.path, file.mode, file.read] }

      assert_equal({
        "lib/libfoo.so.1.0" => nil,
        "lib/libfoo.so.1" => ["lib/libfoo.so.1", 0o755, "foo"],
        "lib/libfoo.so" => ["lib/libfoo.so", 0o644, "INPUT(libfoo.so.1)\n"],
      }, replaced)
    end
  end

  def test_the_files_are_in_the_order_of_their_paths
    Dir.mktmpdir do |dir|
      root = app(dir, "zz" => "z", "lib/libfoo.so.1.0" => "foo", "lib/libfoo.so.1" => "->libfoo.so.1.0", "app/a" => "a")

      assert_equal %w[app/a lib/libfoo.so.1 zz], Fledge::Packages::LinklessFolder.new(root).files.map(&:path)
    end
  end
end
