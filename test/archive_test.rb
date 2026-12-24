# frozen_string_literal: true

require_relative "test_helper"
require "etc"

# Fledge::Archive with the computer's own tar, in folders whose names are
# not ASCII: Windows' tar.exe reads its arguments in the ANSI code page,
# where they are not, and CI runs this test there too. A Windows app's
# .zip, which Windows PowerShell writes there, is BuiltAppTest's: a unit
# test starts no shell.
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

  def test_gnu_tar_and_bsdtar_each_get_their_own_options_for_a_neutral_owner
    assert_equal %w[--owner=0 --group=0 --numeric-owner], Fledge::Archive.owner_options("tar (GNU tar) 1.35\n")
    assert_equal %w[--uid 0 --gid 0 --numeric-owner], Fledge::Archive.owner_options("bsdtar 3.5.3 - libarchive 3.7.4\n")
  end

  def test_busyboxs_tar_which_has_no_such_option_is_refused
    error = assert_raises(Fledge::Error) { Fledge::Archive.owner_options("tar (busybox) 1.37.0\n") }

    assert_equal "this computer's tar is BusyBox's, as Alpine's is, which would record your account as the owner of the app's files in its archive. " \
      "Install GNU tar, as with apk add tar.", error.message
  end

  # Every computer's own tar can pack what its builds write.
  def test_this_computers_tar_can_pack_an_app
    Fledge::Archive.check_packing(Fledge::Archive::TAR_GZ)
    Fledge::Archive.check_packing(Fledge::Archive::ZIP)
  end

  # A computer with no tar where Fledge looks for one (on PATH, or in
  # Windows' System32) is told that every macOS, Linux, and Windows 11 has
  # one.
  def test_a_computer_without_tar_is_told_which_systems_have_one
    Dir.mktmpdir do |dir|
      folder = File.join(dir, "Spiel")
      FileUtils.mkdir_p(folder)
      kept = %w[PATH SystemRoot].to_h { |name| [name, ENV[name]] }
      ENV.update("PATH" => File.join(dir, "empty"), "SystemRoot" => File.join(dir, "empty"))

      error = assert_raises(Fledge::Error) { Fledge::Archive.pack(folder, to: File.join(dir, "Spiel.tar.gz")) }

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
