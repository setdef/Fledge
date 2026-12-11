# frozen_string_literal: true

require_relative "test_helper"

# What of a project's folder ships in its app (Fledge::ProjectFiles).
class ProjectFilesTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def write(path, content = "")
    full = File.join(@dir, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, content)
    full
  end

  def files(**) = Fledge::ProjectFiles.new(Fledge::App.at(File.join(@dir, "app"), home: File.join(@dir, "home")), **)

  def test_entries_leave_out_git_bundlers_own_folders_and_skipped_paths
    write("app/main.rb")
    write("app/helper.rb")
    write("app/.env.example")
    %w[.git/HEAD .bundle/config vendor/bundle/ruby/x.rb vendor/cache/x.gem dist/old/x].each { |path| write("app/#{path}") }
    write("app/vendor/keep.rb")

    paths = files(skip: [File.join(@dir, "app/dist")]).entries.map(&:path)

    assert_equal %w[.env.example helper.rb main.rb vendor vendor/keep.rb], paths
  end

  # A folder a build went to holds a cache directory tag, and stays out
  # of every later build, wherever that one goes.
  def test_entries_leave_out_each_folder_a_cache_directory_tag_marks
    write("app/main.rb")
    write("app/dist/index.html", "the app's own")
    write("app/dist-deb/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55\n")
    write("app/dist-deb/App-x86_64-linux.deb")
    write("app/tmp/builds/CACHEDIR.TAG", "Signature: 8a477f597d28d172789f06886806bc55\n")
    write("app/tmp/builds/App-x86_64-linux/fledge.cfg")
    write("app/notes/CACHEDIR.TAG", "not a tag\n")

    paths = files.entries.map(&:path)

    assert_equal %w[dist dist/index.html main.rb notes notes/CACHEDIR.TAG tmp], paths
  end
end
