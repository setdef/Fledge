# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/computer_folders"

class ComputerFoldersTest < Minitest::Test
  # Folders of a container, which have the shortest paths that the app is
  # built in, and a Windows account's.
  FOLDERS = ComputerFolders.new(["/fledge", "/tmp", "C:/Users/ada"])

  # Text that gives a folder's path: whole, with more below it, after a
  # compiler's option, in a URL, in a binary file, and in Windows' spellings.
  WITH_A_FOLDER = <<~'TEXT'.lines(chomp: true).freeze
    /fledge
    root = "/fledge"
    /tmp/build/lib.rb
    cc -I/fledge/include
    -L/tmp
    file:///fledge/x
    C:/Users/ada
    C:\Users\ada\gems
    "C:\\Users\\ada"
  TEXT

  # Text in which a folder's path is only a part of a longer name or path.
  WITHOUT_A_FOLDER = <<~TEXT.lines(chomp: true).freeze
    require "lib/fledge/cli"
    app/fledge.gemspec
    /fledge.kdl
    https://github.com/setdef/fledge
    /fledgeling
    /tmpfs
    /var/tmp
    $HOME/tmp
    XC:/Users/ada
    C:/Users/adam
  TEXT

  def test_a_file_has_a_folder_whose_path_it_gives
    WITH_A_FOLDER.each { |text| assert FOLDERS.in?(text.b), text }
    assert FOLDERS.in?("length\0/fledge\0".b)
  end

  def test_a_file_doesnt_have_a_folder_whose_path_is_part_of_a_longer_one
    WITHOUT_A_FOLDER.each { |text| refute FOLDERS.in?(text.b), text }
  end

  def test_a_file_that_gives_a_folder_of_this_computer_has_it
    [Dir.home, Dir.tmpdir, Gem.dir, File.expand_path("..", __dir__)].each do |folder|
      assert ComputerFolders.new([folder]).in?("path = \"#{folder}/x\"".b), folder
    end
  end

  def test_a_folder_with_a_name_outside_ascii_is_found_in_a_files_bytes
    assert ComputerFolders.new(["/home/zoë"]).in?("HOME=/home/zoë\n".b)
  end
end
