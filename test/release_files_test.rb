# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/release_files"
require "tmpdir"

# The files a release publishes, gathered from one CI run into the
# artifact Cutter's release job publishes (ci.yml's release-files job):
# the runtimes, the gem, and the licensing page written from those
# runtimes, and no example app.
class ReleaseFilesTest < Minitest::Test
  VERSION = "1.2.3"

  def test_the_runtimes_the_gem_and_the_licensing_page_are_gathered_into_one_folder
    in_folders do |runtimes, gem, page, out|
      gathered = ReleaseFiles.gather(runtimes:, gem:, page:, to: out, version: VERSION)

      expected = (RuntimeBuilder.release_assets(version: VERSION) + ["fledge-#{VERSION}.gem", "fledge-#{VERSION}-licensing.md"]).sort
      assert_equal expected, gathered
      assert_equal expected, Dir.children(out).sort
      assert_equal "# What Ships\n", File.read(File.join(out, "fledge-#{VERSION}-licensing.md"))
      refute_includes gathered, "SHA256SUMS", "Cutter writes it, and refuses one in the artifact"
    end
  end

  def test_runtimes_that_are_not_exactly_the_releases_are_refused_and_nothing_is_gathered
    in_folders do |runtimes, gem, page, out|
      missing = RuntimeBuilder.release_assets(version: VERSION).first
      File.delete(File.join(runtimes, missing))
      File.write(File.join(runtimes, "fledge-runtime-#{VERSION}-x86_64-linux-dev.tar.gz"), "stray")

      error = assert_raises(ReleaseFiles::Mismatch) { ReleaseFiles.gather(runtimes:, gem:, page:, to: out, version: VERSION) }
      assert_equal "The runtimes are not the release's (missing: #{missing}; unexpected: " \
        "fledge-runtime-#{VERSION}-x86_64-linux-dev.tar.gz)", error.message
      refute_path_exists out
    end
  end

  def test_a_gem_of_another_version_is_refused
    in_folders do |runtimes, _, page, out|
      other = File.join(File.dirname(out), "fledge-1.2.2.gem")
      File.write(other, "gem")

      error = assert_raises(ReleaseFiles::Mismatch) { ReleaseFiles.gather(runtimes:, gem: other, page:, to: out, version: VERSION) }
      assert_equal "#{other} is not fledge-#{VERSION}.gem", error.message
      refute_path_exists out
    end
  end

  # A folder as ci.yml's release-files job downloads it, holding exactly
  # the runtimes a release of VERSION publishes, the gem, the licensing
  # page, and the folder to gather into.
  private def in_folders
    Dir.mktmpdir do |dir|
      runtimes = File.join(dir, "runtimes")
      FileUtils.mkdir_p(runtimes)
      RuntimeBuilder.release_assets(version: VERSION).each { |name| File.write(File.join(runtimes, name), name) }
      gem = File.join(dir, "fledge-#{VERSION}.gem")
      File.write(gem, "gem")
      page = File.join(dir, "licensing.md")
      File.write(page, "# What Ships\n")
      yield runtimes, gem, page, File.join(dir, "release")
    end
  end
end
