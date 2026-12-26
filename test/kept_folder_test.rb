# frozen_string_literal: true

require_relative "test_helper"
require "fledge/kept_folder"

# Fledge::KeptFolder, by which what a build unpacks into the cache is
# there whole for every later one.
class KeptFolderTest < Minitest::Test
  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @path = File.join(@dir, "tools", "kept")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def make(text = "whole")
    Fledge::KeptFolder.at(@path, make: "unpack it") do |partial|
      File.write(File.join(partial, "file"), text)
      partial
    end
  end

  def test_it_is_made_once
    2.times { |time| assert_equal @path, make("made #{time}") }

    assert_equal "made 0", File.read(File.join(@path, "file"))
  end

  def test_the_block_says_which_folder_to_keep
    Fledge::KeptFolder.at(@path, make: "unpack it") { |partial| File.join(partial, "top").tap { |top| FileUtils.mkdir(top) } }

    assert_empty Dir.children(@path)
    refute_path_exists "#{@path}.part"
  end

  def test_a_build_that_stops_leaves_none_of_it
    assert_raises(Fledge::Error) do
      Fledge::KeptFolder.at(@path, make: "unpack it") do |partial|
        File.write(File.join(partial, "file"), "half")
        raise Fledge::Error, "no network"
      end
    end

    refute_path_exists @path
    refute_path_exists "#{@path}.part"
  end

  # A build that was killed as it unpacked had no chance to clean up.
  def test_what_a_killed_build_left_is_not_kept
    FileUtils.mkdir_p("#{@path}.part")
    File.write("#{@path}.part/stray", "")

    make

    assert_equal ["file"], Dir.children(@path)
  end
end
