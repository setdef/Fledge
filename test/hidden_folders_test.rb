# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require "macho"

# What Fledge::HiddenFolders takes out of the files a gem's build left: the
# folders of the computer that compiled it.
class HiddenFoldersTest < Minitest::Test
  # A compiler on Windows spells one folder in several ways.
  def test_a_folder_on_a_windows_drive_is_hidden_however_it_is_spelled
    folders = Fledge::HiddenFolders.new(["C:/Users/You/greet"])

    ["C:/Users/You/greet", "c:\\\\users\\\\you\\\\greet", "C:\\Users\\You\\greet", "/c/Users/You/greet"].each do |spelled|
      assert_equal "in /#{'_' * (spelled.size - 1)}/ext", folders.hide("in #{spelled}/ext", name: "a"), spelled
    end
    assert_equal "C:/Users/You/greeting", folders.hide("C:/Users/You/greeting", name: "a")
  end

  LIBSYSTEM = "/usr/lib/libSystem.B.dylib"

  def folders(*folders) = Fledge::HiddenFolders.new(folders)

  # A Mach-O file for +cpu+ with +text+ where the linker left padding after
  # its load commands.
  def macho(text, **)
    Binaries.macho(needed: [LIBSYSTEM], rpaths: %w[@loader_path/a /opt/b], **).dup.tap do |bytes|
      header = MachO::MachOFile.new_from_bin(bytes.dup).header
      at = bytes.index("\0".b * (text.bytesize + 16), header.class.bytesize + header.sizeofcmds) or raise "no room for #{text}"
      bytes[at + 8, text.bytesize] = text.b
    end
  end

  def test_each_folder_is_written_over_by_as_many_bytes_and_what_follows_it_stays
    hidden = folders("/Users/zoë", "/Users/zoë/greet").hide("/Users/zoë/greet/ext:/Users/zoë/.cargo /Users/zoëy /Users/zo", name: "x")

    assert_equal "/________________/ext:/__________/.cargo /Users/zoëy /Users/zo".b, hidden
  end

  def test_content_that_holds_none_is_the_content_itself
    content = "nothing of /usr/lib"

    assert_same content, folders("/Users/you").hide(content, name: "x")
    assert_same content, folders.hide(content, name: "x")
  end

  # Every computer has them, and a program may write to one by its name.
  def test_a_folder_that_every_computer_has_is_left
    text = "/tmp/a.sock /private/tmp/b.sock /"

    assert_same text, folders("/tmp", "/private/tmp", "/").hide(text, name: "x")
  end

  def test_a_folder_reached_by_a_link_goes_by_both_names
    Dir.mktmpdir do |dir|
      real = File.join(File.realpath(dir), "real")
      link = File.join(dir, "link")
      Dir.mkdir(real)
      begin
        File.symlink(real, link)
      rescue NotImplementedError, SystemCallError
        skip "this account may not make a symbolic link"
      end

      refute folders(link).held?(folders(link).hide("#{link}/a #{real}/b", name: "x"))
      assert folders(link).held?("#{real}/b")
    end
  end

  def test_the_developers_folders_come_from_the_environment
    all = Fledge::HiddenFolders.of("/work/build", env: { "HOME" => "/Users/you", "CARGO_HOME" => "/Volumes/cargo" })

    %w[/work/build /Users/you /Volumes/cargo].each { |folder| assert all.held?("#{folder}/x"), folder }
  end

  # The loader on this computer still has to find the libraries, by what
  # the file says it needs and by its run paths.
  def test_a_compiled_file_keeps_what_it_loads_and_is_signed_again
    [macho("/opt/b/greet.o"), macho("/opt/b/greet.o", cpu: "x86_64")].each do |bytes|
      hidden = folders("/opt/b/greet.o", "/usr/lib").hide(bytes, name: "lib/greet.bundle")

      binary = Fledge::Binary::Macho.binary(hidden, "greet.bundle")
      assert_equal [[LIBSYSTEM], %w[@loader_path/a /opt/b]], [binary.needed, binary.rpaths]
      refute_includes hidden, "/opt/b/greet.o"
      refute_empty MachO::MachOFile.new_from_bin(hidden.dup).command(:LC_CODE_SIGNATURE)
    end
  end

  def test_the_files_among_entries_are_changed_and_nothing_else
    entries = [Fledge::Entry.directory("data"), Fledge::Entry.file("data/log", "in /Users/you", mode: 0o755), Fledge::Entry.symlink("log", "data/log")]

    folder, file, link = folders("/Users/you").hide_in(entries)

    assert_equal [entries[0], "in /_________".b, 0o755, entries[2]], [folder, file.content, file.mode, link]
  end

  def test_a_library_for_a_phone_loses_its_absolute_run_paths_too
    Dir.mktmpdir do |dir|
      path = File.join(dir, "greet.bundle")
      File.binwrite(path, macho("/Users/you/greet.o"))

      folders("/Users/you").hide_in_library(path)

      assert_equal ["@loader_path/a"], Fledge::Binary::Macho.binary(File.binread(path), path).rpaths
      refute_includes File.binread(path), "/Users/you"
    end
  end
end
