# frozen_string_literal: true

require "stringio"
require_relative "test_helper"
require "fledge/file_lock"

# Fledge::FileLock, by which processes that write one file take turns.
class FileLockTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    @path = File.join(@dir, "file")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_holding_the_lock_answers_what_the_block_does_without_a_word
    log = StringIO.new

    assert_equal 1, Fledge::FileLock.hold(@path, waiting: "waiting", log:) { 1 }
    assert_equal "", log.string
    assert_path_exists "#{@path}.lock"
  end

  def test_one_that_waits_with_no_log_takes_its_turn_without_a_word
    order = [] # : Array[Symbol]
    thread = nil
    Fledge::FileLock.hold(@path, waiting: "unused") do
      thread = Thread.new { Fledge::FileLock.hold(@path, waiting: "waiting for another") { order << :second } }
      sleep 0.05 while thread.status == "run"
      order << :first
    end
    thread.join

    assert_equal [:first, :second], order
  end

  def test_one_that_finds_the_lock_held_says_it_waits_and_takes_its_turn
    log = StringIO.new
    order = [] # : Array[Symbol]
    thread = nil
    Fledge::FileLock.hold(@path, waiting: "unused") do
      thread = Thread.new { Fledge::FileLock.hold(@path, waiting: "waiting for another", log:) { order << :second } }
      sleep 0.01 until log.string.include?("waiting") || !thread.alive?
      order << :first
    end
    thread.join

    assert_equal [:first, :second], order
    assert_equal "waiting for another\n", log.string
  end
end
