# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/stand_in_makensis"
require_relative "../lib/fledge/makensis"

# Fledge::Makensis: the makensis that a Mac or a Linux computer takes from
# Fledge's release.
class MakensisFetchTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    @linux = Fledge::Platform.find("aarch64-linux")
    @runtimes = Fledge::Runtimes.new(folder: @dir, unchecked: true)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_it_is_unpacked_into_the_builds_work_folder
    StandInMakensis.write(@dir, @linux)
    work = File.join(@dir, "work")

    path = Fledge::Makensis.fetch(@linux, runtimes: @runtimes, work:)

    assert_equal "makensis", File.basename(path)
    assert path.start_with?("#{work}/")
    assert_path_exists path
  end

  def test_a_computer_that_cant_get_it_is_told_what_is_left_to_do
    error = assert_raises(Fledge::Error) { Fledge::Makensis.fetch(@linux, runtimes: @runtimes, work: @dir) }

    missing, left = error.message.lines
    assert_includes missing, "which has no fledge-makensis-#{Fledge::VERSION}-aarch64-linux-musl.tar.gz"
    assert_includes left, "No app was written, since fledge writes its setup program with makensis."
    assert_includes left, "docs/how-to/runtimes.md#makensis-for-a-windows-app"
  end
end
