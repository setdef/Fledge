# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/debian_package"
require "etc"

# What Fledge::Archive packs, unpacked and read by the computer's own
# tar, in folders whose names are not ASCII: Windows' tar.exe reads its
# arguments in the ANSI code page, where they are not, and CI runs this
# test there too. ArchiveWriterTest has what the archive holds.
class ArchiveTest < Minitest::Test
  def test_an_app_packs_and_unpacks_in_folders_named_outside_ascii
    Dir.mktmpdir do |dir|
      place = File.join(dir, "Mein Ort", "Prüfung 日本")
      folder = File.join(place, "Spiel-x86_64-linux")
      FileUtils.mkdir_p(File.join(folder, "app"))
      File.binwrite(File.join(folder, "app", "main.rb"), "puts 1\n")
      File.binwrite(File.join(folder, "notes.txt"), "")
      extension = Fledge::Archive::TAR_GZ

      archive = Fledge::Archive.pack(folder, to: "#{folder}#{extension}")
      elsewhere = Fledge::Archive.pack(folder, to: File.join(dir, "Mein Ort", "anderswo#{extension}"))
      into = Fledge::Archive.unpack(archive, into: File.join(place, "Entpackt 日本"))

      assert_equal "puts 1\n", File.binread(File.join(into, "Spiel-x86_64-linux", "app", "main.rb"))
      assert_includes Fledge::Archive.names(elsewhere).map { |name| name.chomp("/") }, "Spiel-x86_64-linux/app/main.rb"
      assert_equal "puts 1\n", Fledge::Archive.read(archive, "Spiel-x86_64-linux/app/main.rb")
    end
  end

  # A Linux runtime's libruby.so is a link, which the linker reads on Windows
  # too. One link may lead to another, and one to nothing that is there.
  def test_an_archive_unpacks_with_a_copy_in_the_place_of_each_link
    Dir.mktmpdir do |dir|
      folder = File.join(dir, "runtime")
      FileUtils.mkdir_p(File.join(folder, "lib"))
      File.binwrite(File.join(folder, "lib", "libruby.so.4.1.0"), "ruby")
      links = { "lib/libruby.so" => "libruby.so.4.1", "lib/libruby.so.4.1" => "libruby.so.4.1.0", "lib/absent" => "nowhere" }.to_h { |path, link| [path, Fledge::Entry.symlink(path, link)] }
      archive = Fledge::Archive.pack(folder, to: File.join(dir, "runtime.tar.gz"), known: links)

      into = File.join(Fledge::Archive.unpack_without_links(archive, into: File.join(dir, "out")), "runtime", "lib")

      assert_equal %w[libruby.so libruby.so.4.1 libruby.so.4.1.0], Dir.children(into).sort
      Dir.children(into).each { |name| assert_equal ["file", "ruby"], [File.ftype(File.join(into, name)), File.binread(File.join(into, name))] }
    end
  end

  # A runtime's launchers and tools alone, which is what fledge build
  # --from on Windows needs of one.
  def test_only_the_paths_asked_for_are_unpacked_with_what_they_hold
    Dir.mktmpdir do |dir|
      folder = File.join(dir, "runtime")
      FileUtils.mkdir_p(File.join(folder, "tools", "nsis"))
      FileUtils.mkdir_p(File.join(folder, "lib"))
      %w[launcher tools/nsis/makensis lib/big].each { |path| File.binwrite(File.join(folder, path), path) }
      archive = Fledge::Archive.pack(folder, to: File.join(dir, "runtime.tar.gz"))

      into = Fledge::Archive.unpack(archive, into: File.join(dir, "out"), only: %w[runtime/launcher runtime/tools])

      assert_equal %w[launcher tools tools/nsis tools/nsis/makensis], Dir.glob("**/*", base: File.join(into, "runtime")).sort
    end
  end

  # The names in DebianPackage::DATA, read with the program +xz+.
  def names_unpacked_by(xz)
    Dir.mktmpdir do |dir|
      archive = File.join(dir, "data.tar.xz")
      File.binwrite(archive, DebianPackage::DATA)
      names = []
      Fledge::Archive::TarEntries.new(StringIO.new(Fledge::Archive.unxz(archive, xz:)), archive).each { |name, _, _| names << name }
      names
    end
  end

  def test_a_tar_compressed_by_xz_is_read
    assert_equal %w[usr/include/one.h usr/lib/aarch64-linux-gnu/crti.o], names_unpacked_by("xz")
  end

  # The tar of macOS and Windows takes the place of xz, which they lack. GNU
  # tar can't: it runs xz itself.
  def test_a_computer_without_xz_reads_it_with_its_tar_or_is_told_to_install_xz
    if IO.popen([Fledge::Archive.tar, "--version"], &:read).include?("bsdtar")
      assert_equal %w[usr/include/one.h usr/lib/aarch64-linux-gnu/crti.o], names_unpacked_by("no-such-xz")
    else
      error = assert_raises(Fledge::Command::Missing) { names_unpacked_by("no-such-xz") }
      assert_includes error.message, "Install xz"
    end
  end

  # A computer with no tar where Fledge looks for one (on PATH, or in
  # Windows' System32) is told that every macOS, Linux, and Windows 11 has
  # one.
  def test_a_computer_without_tar_is_told_which_systems_have_one
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, "Spiel.tar.gz"), "")
      kept = %w[PATH SystemRoot].to_h { |name| [name, ENV[name]] }
      ENV.update("PATH" => File.join(dir, "empty"), "SystemRoot" => File.join(dir, "empty"))

      error = assert_raises(Fledge::Error) { Fledge::Archive.unpack(File.join(dir, "Spiel.tar.gz"), into: File.join(dir, "out")) }

      assert_match(/\Afledge could not run tar(\.exe)? \(.*\)\. Every macOS, Linux, and Windows 11 or newer has one; install tar\.\z/, error.message)
    ensure
      ENV.update(kept) if kept
    end
  end

  # A relative archive path names a file in the folder fledge build runs
  # in, wherever tar runs.
  def test_a_relative_archive_path_is_the_callers
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        FileUtils.mkdir_p("dist/Hello-x86_64-linux")
        File.write("dist/Hello-x86_64-linux/hello.rb", "")
        FileUtils.mkdir_p("out")
        Fledge::Archive.pack("dist/Hello-x86_64-linux", to: "out/hello.tar.gz")

        assert_includes Fledge::Archive.names("out/hello.tar.gz").map { |name| name.chomp("/") }, "Hello-x86_64-linux/hello.rb"
      end
    end
  end

  # An archive meant to be passed on records no account of the one that
  # packed it: owner id 0, with no names, as tar's own listing shows.
  def test_an_archive_records_a_neutral_owner_not_the_packers
    Dir.mktmpdir do |dir|
      folder = File.join(dir, "Hello-x86_64-linux")
      FileUtils.mkdir_p(File.join(folder, "app"))
      File.binwrite(File.join(folder, "app", "main.rb"), "puts 1\n")

      archive = Fledge::Archive.pack(folder, to: "#{folder}#{Fledge::Archive::TAR_GZ}")

      listing = Fledge::Command.read(Fledge::Archive.tar, "-tvzf", archive, install: "").lines
      assert_equal 3, listing.size
      # Windows has no account database for Etc to read, so there is no name
      # to look for there; the ids are still checked.
      packer = Etc.getpwuid(Process.uid)&.name
      listing.each do |line|
        assert_match(%r{\s0[ /]+0\s}, line)
        refute_match(/#{Regexp.escape(packer)}\s/, line) if packer
        refute_match(/\sroot\s|\swheel\s/, line)
      end
    end
  end
end
