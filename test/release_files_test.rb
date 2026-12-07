# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/release_files"
require "tmpdir"

# The files a release publishes, gathered from one CI run into the
# artifact Cutter's release job publishes (ci.yml's release-files job).
class ReleaseFilesTest < Minitest::Test
  VERSION = "1.2.3"

  def test_the_runtimes_the_examples_and_the_gem_are_gathered_into_one_folder
    in_folders do |runtimes, examples, gem, out|
      gathered = ReleaseFiles.gather(runtimes:, examples:, gem:, to: out, version: VERSION)

      expected = (RuntimeBuilder.release_assets(version: VERSION) + ReleaseExamples.assets(version: VERSION) + ["fledge-#{VERSION}.gem"]).sort
      assert_equal expected, gathered
      assert_equal expected, Dir.children(out).sort
      refute_includes gathered, "SHA256SUMS", "Cutter writes it, and refuses one in the artifact"
    end
  end

  def test_runtimes_that_are_not_exactly_the_releases_are_refused_and_nothing_is_gathered
    in_folders do |runtimes, examples, gem, out|
      missing = RuntimeBuilder.release_assets(version: VERSION).first
      File.delete(File.join(runtimes, missing))
      File.write(File.join(runtimes, "fledge-runtime-#{VERSION}-x86_64-linux-dev.tar.gz"), "stray")

      error = assert_raises(ReleaseFiles::Mismatch) { ReleaseFiles.gather(runtimes:, examples:, gem:, to: out, version: VERSION) }
      assert_equal "The runtimes are not the release's (missing: #{missing}; unexpected: " \
        "fledge-runtime-#{VERSION}-x86_64-linux-dev.tar.gz)", error.message
      refute_path_exists out
    end
  end

  def test_examples_that_are_not_exactly_the_releases_are_refused
    in_folders do |runtimes, examples, gem, out|
      File.delete(File.join(examples, ReleaseExamples.assets(version: VERSION).first))

      error = assert_raises(ReleaseFiles::Mismatch) { ReleaseFiles.gather(runtimes:, examples:, gem:, to: out, version: VERSION) }
      assert_match(/\AThe examples are not the release's \(missing: #{Regexp.escape(ReleaseExamples.assets(version: VERSION).first)}; unexpected: \)\z/, error.message)
      refute_path_exists out
    end
  end

  def test_a_gem_of_another_version_is_refused
    in_folders do |runtimes, examples, _, out|
      other = File.join(File.dirname(out), "fledge-1.2.2.gem")
      File.write(other, "gem")

      error = assert_raises(ReleaseFiles::Mismatch) { ReleaseFiles.gather(runtimes:, examples:, gem: other, to: out, version: VERSION) }
      assert_equal "#{other} is not fledge-#{VERSION}.gem", error.message
      refute_path_exists out
    end
  end

  # Folders as ci.yml's release-files job downloads them, holding exactly
  # what a release of VERSION publishes, and the folder to gather into.
  private def in_folders
    Dir.mktmpdir do |dir|
      runtimes = File.join(dir, "runtimes")
      examples = File.join(dir, "examples")
      [runtimes, examples].each { |folder| FileUtils.mkdir_p(folder) }
      RuntimeBuilder.release_assets(version: VERSION).each { |name| File.write(File.join(runtimes, name), name) }
      ReleaseExamples.assets(version: VERSION).each { |name| File.write(File.join(examples, name), name) }
      gem = File.join(dir, "fledge-#{VERSION}.gem")
      File.write(gem, "gem")
      yield runtimes, examples, gem, File.join(dir, "release")
    end
  end
end
