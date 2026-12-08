# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/shared_builds"

# The builds the processes of one test run make once and share
# (test/support/shared_builds.rb): each SharedBuilds here on one folder
# stands in for another process of the run.
class SharedBuildsTest < Minitest::Test
  def setup
    @root = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def test_the_first_to_ask_builds_in_a_folder_of_the_keys_own_and_the_rest_take_its_paths
    folders = []
    first = SharedBuilds.new(@root).fetch("hello") do |dir|
      folders << dir
      File.write(File.join(dir, "Hello.tar.gz"), "")
      [File.join(dir, "Hello.tar.gz")]
    end

    assert_equal [[]], folders.map { |dir| Dir.children(dir) - ["Hello.tar.gz"] }
    assert_equal first, SharedBuilds.new(@root).fetch("hello") { flunk "built hello again" }
    refute_equal first, SharedBuilds.new(@root).fetch("probe") { |dir| [File.join(dir, "Probe.tar.gz")] }
  end

  def test_a_build_that_fails_leaves_the_key_to_the_next_to_ask
    assert_raises(RuntimeError) { SharedBuilds.new(@root).fetch("hello") { raise "the build failed" } }

    assert_equal ["again"], SharedBuilds.new(@root).fetch("hello") { ["again"] }
  end

  # Two processes that ask for one key at once build it once: the second
  # waits on the key's lock until the first has recorded its paths.
  def test_one_that_asks_while_another_builds_waits_and_takes_its_paths
    building = Queue.new
    finish = Queue.new
    builds = 0
    first = Thread.new do
      SharedBuilds.new(@root).fetch("hello") do |dir|
        builds += 1
        building << true
        finish.pop
        [File.join(dir, "Hello.tar.gz")]
      end
    end
    building.pop
    second = Thread.new { SharedBuilds.new(@root).fetch("hello") { (builds += 1) && [] } }
    Thread.pass until second.stop?
    finish << true

    assert_equal [first.value, 1], [second.value, builds]
  end

  def test_a_process_shares_the_folder_its_parallel_run_names_or_else_has_one_of_its_own
    own = SharedBuilds.at({}).root

    assert_equal @root, SharedBuilds.at({ ParallelRuns::BUILDS => @root }).root
    assert_path_exists own
    refute_equal @root, own
  end
end
