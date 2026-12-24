# frozen_string_literal: true

require_relative "test_helper"
require "rubygems/package"
require "zlib"
require "zip"

# The .tar.gz and .zip Fledge writes (Fledge::Archive.pack), the same on
# every system: a file's bytes from the disk, and its mode and links from
# what the caller knows, or else from the disk.
class ArchiveWriterTest < Minitest::Test
  LONG = "#{'d' * 90}/#{'n' * 120}"

  def setup
    @dir = Dir.mktmpdir
    @folder = File.join(@dir, "App")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def write(path, content = path)
    full = File.join(@folder, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.binwrite(full, content)
    full
  end

  def known(*entries)
    entries.to_h { |entry| [entry.path, entry] }
  end

  def tar(known = nil)
    Fledge::Archive.pack(@folder, to: File.join(@dir, "App.tar.gz"), known:)
  end

  def headers(archive)
    Fledge::Archive::Headers.read(archive).to_h { |entry| [entry.path, [entry.type, entry.mode, entry.link]] }
  end

  def test_modes_and_links_are_those_the_caller_knows_whatever_the_disk_says
    write("bin/ruby")
    write("lib/libruby.so")
    write("fledge.cfg")

    found = headers(tar(known(Fledge::Entry.file("bin/ruby", "", mode: 0o755), Fledge::Entry.file("lib/libruby.so", "", mode: 0o600),
      Fledge::Entry.directory("lib", mode: 0o700), Fledge::Entry.symlink("lib/current", "libruby.so"))))

    assert_equal({
      "App" => [:directory, 0o755, ""],
      "App/bin" => [:directory, 0o755, ""],
      "App/bin/ruby" => [:file, 0o755, ""],
      "App/fledge.cfg" => [:file, 0o644, ""],
      "App/lib" => [:directory, 0o700, ""],
      "App/lib/current" => [:symlink, 0o777, "libruby.so"],
      "App/lib/libruby.so" => [:file, 0o600, ""],
    }, found)
  end

  # A link the build knows stands for whatever the disk has in its place,
  # such as the copy of a folder that a disk with no links holds.
  def test_a_known_link_ships_as_a_link_in_place_of_what_the_disk_has_there
    write("lib/ruby/a.rb")

    found = headers(tar(known(Fledge::Entry.symlink("lib", "Resources/lib"))))

    assert_equal ["App", "App/lib"], found.keys
    assert_equal [:symlink, 0o777, "Resources/lib"], found.fetch("App/lib")
  end

  def test_a_link_on_the_disk_that_the_caller_does_not_know_stops_it
    skip "a disk of Windows takes no link without a right not every account has" if Gem.win_platform?
    write("a")
    File.symlink("a", File.join(@folder, "b"))

    error = assert_raises(Fledge::Error) { tar({}) }

    assert_equal "#{File.join(@folder, 'b')} is a symbolic link that the build did not make, so its archive can't say where it leads", error.message
  end

  def test_an_entry_holds_the_files_bytes_and_a_neutral_owner
    write("main.rb", "puts 1\n" * 1000)

    entries = Zlib::GzipReader.open(tar) do |gzip|
      Gem::Package::TarReader.new(gzip).map { |entry| [entry.full_name, entry.read, entry.header.uid, entry.header.gid, entry.header.uname, entry.header.gname] }
    end

    assert_equal [["App/", "", 0, 0, "", ""], ["App/main.rb", "puts 1\n" * 1000, 0, 0, "", ""]], entries
  end

  def test_long_paths_and_names_outside_ascii_keep_their_names
    write(LONG)
    write("Prüfung/日本.rb")
    write("#{'x' * 150}/short")

    archive = tar

    assert_equal ["App", "App/Prüfung", "App/Prüfung/日本.rb", "App/#{'d' * 90}", "App/#{LONG}", "App/#{'x' * 150}", "App/#{'x' * 150}/short"].sort,
      headers(archive).keys.sort
  end

  def test_a_long_link_target_keeps_its_name
    write("a")

    found = headers(tar(known(Fledge::Entry.symlink("long", "t" * 120), Fledge::Entry.symlink("outside-ascii", "日本"))))

    assert_equal ["t" * 120, "日本"], [found.fetch("App/long").last, found.fetch("App/outside-ascii").last]
  end

  def test_the_systems_tar_unpacks_what_it_writes
    write(LONG)
    write("Prüfung/a.rb")
    into = Fledge::Archive.unpack(tar, into: File.join(@dir, "out"))

    assert_equal LONG, File.binread(File.join(into, "App", LONG))
    assert_path_exists File.join(into, "App", "Prüfung", "a.rb") unless Gem.win_platform?
  end

  def test_a_zip_holds_each_file_and_each_empty_folder_under_the_folders_name
    write("Hello.exe", "MZ" * 4000)
    write("app/日本.rb", "puts 1\n")
    FileUtils.mkdir_p(File.join(@folder, "empty"))

    archive = Fledge::Archive.pack(@folder, to: File.join(@dir, "App.zip"))

    Zip::File.open(archive) do |zip|
      assert_equal ["App/Hello.exe", "App/app/日本.rb", "App/empty/"], zip.map { |entry| entry.name.dup.force_encoding(Encoding::UTF_8) }.sort
      assert_equal "MZ" * 4000, zip.read("App/Hello.exe")
      assert zip.all? { |entry| entry.gp_flags.anybits?(Zip::Entry::EFS) }
    end
  end

  # A folder comes before what it holds, and that before a sibling whose
  # name only begins the same, whatever order the disk lists them in and
  # though the disk lacks a link.
  # A .zip is a Windows app's, whose files have no modes there. rubyzip
  # records them on a computer that has them and not on Windows, so an app
  # would differ by where it was built.
  def test_a_zip_records_no_modes_on_any_computer
    write("tool.sh")
    Fledge::Archive.pack(@folder, to: File.join(@dir, "App.zip"), known: known(Fledge::Entry.file("tool.sh", "", mode: 0o755)))

    Zip::File.open(File.join(@dir, "App.zip")) do |zip|
      assert_equal [[Zip::FSTYPE_FAT, nil]], zip.map { |entry| [entry.fstype, entry.unix_perms] }
    end
  end

  def test_members_are_in_the_order_of_their_names_with_each_folder_before_what_it_holds
    write("a-c")
    write("a/b")

    members = Fledge::Archive::Members.new(@folder, known: known(Fledge::Entry.symlink("0", "a-c"), Fledge::Entry.file("gone", ""))).to_a

    assert_equal ["App", "App/0", "App/a", "App/a/b", "App/a-c"], members.map(&:name)
  end

  def test_a_member_has_the_time_its_file_was_written_and_a_link_the_disk_lacks_has_the_builds
    File.utime(1_000_000, 1_000_000, write("a"))
    before = Time.now.to_i

    members = Fledge::Archive::Members.new(@folder, known: known(Fledge::Entry.symlink("b", "a"))).to_a.to_h { |member| [member.name, member.time] }

    assert_equal 1_000_000, members.fetch("App/a")
    assert_includes before..(Time.now.to_i), members.fetch("App/b")
  end

  def test_a_zip_takes_no_symbolic_link
    write("a")

    error = assert_raises(Fledge::Error) do
      Fledge::Archive.pack(@folder, to: File.join(@dir, "App.zip"), known: known(Fledge::Entry.symlink("b", "a")))
    end

    assert_equal "App/b is a symbolic link, which a .zip for Windows cannot hold. Replace it with what it points to.", error.message
  end

  def test_packing_replaces_an_archive_that_is_there
    write("a")
    File.binwrite(File.join(@dir, "App.tar.gz"), "old")

    assert_equal ["App", "App/a"], headers(tar).keys
  end
end
