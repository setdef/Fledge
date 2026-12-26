# frozen_string_literal: true

require_relative "test_helper"

class EntryTest < Minitest::Test
  def test_constructors_set_type_mode_content_and_link
    file = Fledge::Entry.file("a/b.rb", "x")
    executable = Fledge::Entry.file("run", "#!", mode: 0o755)
    folder = Fledge::Entry.directory("a")
    link = Fledge::Entry.symlink("c", "a")

    assert_equal [:file, 0o644, "x", ""], [file.type, file.mode, file.content, file.link]
    assert_equal 0o755, executable.mode
    assert_equal [:directory, 0o755, "", ""], [folder.type, folder.mode, folder.content, folder.link]
    assert_equal [:symlink, "", "a"], [link.type, link.content, link.link]
  end

  def test_unsafe_paths_are_refused
    ["", "/etc/passwd", "../up", "a/../../up", "a//b", "./a", "a/", "a\\b", "C:", "a\0b"].each do |path|
      error = assert_raises(Fledge::Error, path.inspect) { Fledge::Entry.file(path, "") }
      assert_equal "#{path.inspect} is not a safe path for a file in an app", error.message
    end
  end

  def test_unsafe_paths_are_refused_by_with_too
    entry = Fledge::Entry.file("a", "")

    assert_raises(Fledge::Error) { entry.with(path: "../a") }
  end

  def test_unknown_types_are_refused
    assert_raises(ArgumentError) { Fledge::Entry.new(path: "a", type: :fifo, mode: 0o644) }
  end

  def test_write_into_creates_files_folders_and_links_with_their_modes
    Dir.mktmpdir do |root|
      Fledge::Entry.directory("bin", mode: 0o700).write_into(root)
      Fledge::Entry.file("deep/er/run", "#!/bin/sh\n", mode: 0o755).write_into(root)
      Fledge::Entry.symlink("bin/link", "../deep/er/run").write_into(root)

      assert_equal "#!/bin/sh\n", File.read(File.join(root, "deep/er/run"))
      assert_equal "../deep/er/run", File.readlink(File.join(root, "bin/link"))
      unless Gem.win_platform?
        assert_equal 0o700, File.stat(File.join(root, "bin")).mode & 0o777
        assert_equal 0o755, File.stat(File.join(root, "deep/er/run")).mode & 0o777
      end
    end
  end

  def test_write_into_refuses_to_write_through_a_symlink
    Dir.mktmpdir do |root|
      Dir.mktmpdir do |outside|
        Fledge::Entry.symlink("escape", outside).write_into(root)

        error = assert_raises(Fledge::Error) { Fledge::Entry.file("escape/owned", "x").write_into(root) }
        assert_includes error.message, "would be written through the symlink"
        assert_empty Dir.children(outside)
      end
    end
  end

  # An archive can name one path twice: a link first, and then what a
  # careless writer would put where the link leads, bytes and mode.
  def test_write_into_refuses_a_path_where_a_symlink_is
    Dir.mktmpdir do |root|
      Dir.mktmpdir do |outside|
        file, folder = File.join(outside, "file"), File.join(outside, "folder")
        File.write(file, "theirs")
        Dir.mkdir(folder, 0o700)
        kept = [file, folder].map { |path| File.stat(path).mode }
        { "to a file" => file, "to a folder" => folder, "to nothing" => File.join(outside, "new") }.each do |name, target|
          Fledge::Entry.symlink(name, target).write_into(root)
          [Fledge::Entry.file(name, "x", mode: 0o755), Fledge::Entry.directory(name), Fledge::Entry.symlink(name, "elsewhere")].each do |entry|
            error = assert_raises(Fledge::Error, "a #{entry.type} over a link #{name}") { entry.write_into(root) }
            assert_includes error.message, "#{name.inspect} would be written through the symlink"
          end
          assert_equal target, File.readlink(File.join(root, name))
        end

        assert_equal %w[file folder], Dir.children(outside).sort
        assert_equal "theirs", File.read(file)
        assert_equal kept, [file, folder].map { |path| File.stat(path).mode }
      end
    end
  end

  def test_walk_lists_folders_before_contents_in_name_order_and_normalizes_modes
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "b/c"))
      File.write(File.join(root, "b/c/z.rb"), "z")
      File.write(File.join(root, "a.sh"), "#!/bin/sh\n")
      File.chmod(0o700, File.join(root, "a.sh"))
      File.write(File.join(root, "b/private.txt"), "p")
      File.chmod(0o600, File.join(root, "b/private.txt"))
      File.symlink("b/c", File.join(root, "link")) unless Gem.win_platform?

      entries = Fledge::Entry.walk(root)

      paths = entries.map(&:path)
      expected = Gem.win_platform? ? %w[a.sh b b/c b/c/z.rb b/private.txt] : %w[a.sh b b/c b/c/z.rb b/private.txt link]
      assert_equal expected, paths
      by_path = entries.to_h { |entry| [entry.path, entry] }
      assert_equal "z", by_path.fetch("b/c/z.rb").content
      assert_equal 0o644, by_path.fetch("b/private.txt").mode
      assert_equal 0o755, by_path.fetch("b").mode
      assert_equal 0o755, by_path.fetch("a.sh").mode unless Gem.win_platform?
      assert_equal [:symlink, "b/c"], [by_path.fetch("link").type, by_path.fetch("link").link] unless Gem.win_platform?
    end
  end

  def test_walk_leaves_out_each_path_its_block_picks_and_what_a_folder_holds
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "a/out/x"))
      FileUtils.mkdir_p(File.join(root, "out"))
      File.write(File.join(root, "a/out/x/f"), "f")
      File.write(File.join(root, "out.rb"), "")
      File.write(File.join(root, "main.rb"), "")
      asked = []

      paths = Fledge::Entry.walk(root) do |path, full|
        asked << [path, full]
        %w[out out.rb].include?(File.basename(path))
      end.map(&:path)

      assert_equal %w[a main.rb], paths
      assert_equal %w[a a/out main.rb out out.rb].map { |path| [path, File.join(File.expand_path(root), path)] }, asked, "nothing under a folder left out is asked about"
    end
  end

  def test_at_reads_only_the_paths_it_is_given_with_the_folders_above_them
    Dir.mktmpdir do |root|
      FileUtils.mkdir_p(File.join(root, "b/c"))
      File.write(File.join(root, "b/c/z.rb"), "z")
      File.write(File.join(root, "b/c/unwanted.rb"), "unwanted")
      File.write(File.join(root, "a.sh"), "#!/bin/sh\n")
      File.chmod(0o700, File.join(root, "a.sh"))
      File.symlink("z.rb", File.join(root, "b/c/link")) unless Gem.win_platform?

      entries = Fledge::Entry.at(root, [*("b/c/link" unless Gem.win_platform?), "b/c/z.rb", "a.sh"])

      by_path = entries.to_h { |entry| [entry.path, entry] }
      assert_equal Gem.win_platform? ? %w[a.sh b b/c b/c/z.rb] : %w[a.sh b b/c b/c/link b/c/z.rb], entries.map(&:path)
      assert_equal [:directory, :file, "z"], [by_path.fetch("b/c").type, by_path.fetch("b/c/z.rb").type, by_path.fetch("b/c/z.rb").content]
      assert_equal 0o755, by_path.fetch("a.sh").mode unless Gem.win_platform?
      assert_equal [:symlink, "z.rb"], [by_path.fetch("b/c/link").type, by_path.fetch("b/c/link").link] unless Gem.win_platform?
    end
  end
end
