# frozen_string_literal: true

require "stringio"
require_relative "test_helper"
require_relative "support/outfit_pair"
require_relative "../tasks/chosen_rubies"

# ChosenRubies, which gathers the rubies that CI checks a project's choice
# with, for the kits of a run.
class ChosenRubiesTaskTest < Minitest::Test
  # A download cache that has any file, and remembers which it was asked for.
  class Downloads
    attr_reader :asked

    def initialize(dir)
      @dir = dir
      @asked = []
    end

    def fetch(url, _sha256)
      @asked << url
      File.join(@dir, File.basename(url)).tap { |path| File.write(path, "archive") }
    end
  end

  def setup
    @dir = Dir.mktmpdir
    @kits = File.join(@dir, "kits")
    FileUtils.mkdir_p(@kits)
    @out = StringIO.new
    @downloads = Downloads.new(@dir)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Gathers what goes beside a kit tested with the archive +name+.
  def keep(name)
    pair = OutfitPair.new(@dir)
    url = OutfitPair.url("9.9.9", name)
    FileUtils.cp(pair.kit(pair.outfit(url), url), File.join(@kits, "fledge-kit-0.0.0-x86_64-linux.tar.gz"))
    ChosenRubies.keep(@kits, downloads: @downloads, out: @out)
  end

  def pinned = ChosenRubies.releases.values

  # The line of Ruby of the pinned releases.
  def line = pinned.first.archives.keys.first[ChosenRubies::ARCHIVE, :line]

  def test_each_release_puts_its_archive_for_a_kits_platform_in_a_folder_of_its_own
    keep("ruby-#{line}.9.x86_64_linux.tar.gz")

    expected = pinned.map { |release| "#{release.choice.folder}/#{release.archives.keys.find { |name| name.end_with?('.x86_64_linux.tar.gz') }}" }
    assert_equal expected.sort, Dir.glob("outfit-rb/**/*.tar.gz", base: @kits).sort
    assert_empty @out.string
  end

  # The move to a new line of Ruby reaches a release with nobody in the path
  # (issue 297), so nothing fails for want of a ruby of that line, and the
  # run's page says that nothing is checked.
  def test_kits_of_another_line_of_ruby_get_nothing_and_a_warning_says_so
    keep("ruby-99.0.0.x86_64_linux.tar.gz")

    assert_empty @downloads.asked + Dir.glob("outfit-rb/**/*", base: @kits)
    warnings = @out.string.lines

    assert_equal 2, warnings.size
    assert_equal "::warning title=Nothing checks a chosen ruby::No app is checked on a ruby that its project chose: chosen-rubies in .config/ci-pins.yml " \
      "has #{pinned.first.choice}, Ruby #{line}, and the runtimes are Ruby 99.0. Pin two releases of outfit-rb/builds that are Ruby 99.0 there.\n", warnings.first
  end

  # Two releases, neither the one that the kits are tested with, so that
  # each kit is fitted to another ruby: one whose standard library is in a
  # folder of the tested one's name, and one whose isn't.
  def test_the_pins_hold_two_releases_with_a_ruby_for_every_platform
    tested = YAML.safe_load_file(File.expand_path("../runtime/sources.yml", __dir__)).fetch("outfit")
    names = tested.fetch("platforms").values.map { |kinds| File.basename(kinds.fetch("default").fetch("url")) }

    assert_equal %w[laid-out-alike laid-out-otherwise], ChosenRubies.releases.keys
    pinned.each do |release|
      refute_equal tested.fetch("version"), release.choice.release
      assert_empty names.reject { |name| release.beside(name) }, release.choice.to_s
    end
  end
end
