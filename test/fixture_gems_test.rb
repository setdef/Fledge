# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/fixture_gems"

# The .gem files fixtures keep (tasks/fixture_gems.rb) hold what their
# sources in test/fixtures/gems hold, and the fixture's Gemfile.lock checks
# each by its SHA-256, so a change to a source cannot leave a fixture
# building an older gem.
class FixtureGemsTest < Minitest::Test
  KEPT = FixtureGems.kept.freeze

  def test_fixtures_keep_fixture_gems_in_vendor_cache_and_in_a_mirrors_folder
    folders = KEPT.map { |path| File.basename(File.dirname(path)) }

    assert_includes folders, "cache"
    assert_includes folders, "mirror"
  end

  def test_the_gem_file_of_bundler_a_fixture_keeps_is_no_gem_written_for_the_tests
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "vendor", "cache"))
      %w[bundler-4.0.20.gem ledger-1.0.0.gem].each { |name| FileUtils.touch(File.join(dir, "vendor", "cache", name)) }

      assert_equal [File.join(dir, "vendor", "cache", "ledger-1.0.0.gem")], FixtureGems.kept([dir])
    end
  end

  def test_a_kept_gems_lockfile_is_its_fixtures
    assert_equal "/f/my_cool_app/Gemfile.lock", FixtureGems.lockfile("/f/my_cool_app/vendor/cache/ledger-1.0.0.gem")
    assert_equal "/f/real_gems/Gemfile.lock", FixtureGems.lockfile("/f/real_gems/mirror/relay-1.0.0.gem")
  end

  def test_each_kept_gem_holds_its_sources_files_and_spec
    KEPT.each do |path|
      expected = FixtureGems.spec(File.basename(path))
      refute_nil expected, "#{path} is no gem test/fixtures/gems builds; run rake test:fixture_gems after changing a source"
      package = Gem::Package.new(path)

      assert_equal spec_facts(expected), spec_facts(package.spec), "#{path}'s spec; run rake test:fixture_gems"
      assert_equal FixtureGems.sources(expected).transform_values { |source| File.binread(source) }, files(path),
        "#{path}'s files; run rake test:fixture_gems"
    end
  end

  def test_each_kept_gem_is_the_one_its_fixtures_lockfile_checks
    KEPT.each do |path|
      spec = Gem::Package.new(path).spec
      lockfile = File.binread(FixtureGems.lockfile(path))

      assert_includes lockfile, "\n  #{FixtureGems.lock_name(spec)} sha256=#{Digest::SHA256.file(path).hexdigest}\n", "#{path}; run rake test:fixture_gems"
    end
  end

  # A platform build is the source build's Ruby files, for older Rubies,
  # with nothing to compile and nothing to depend on.
  def test_a_platform_build_admits_no_runtimes_ruby
    spec = FixtureGems.spec("ledger-1.0.0-x86_64-linux-gnu.gem")

    assert_equal [["lib/ledger.rb"], [], [], false], [spec.files, spec.extensions, spec.dependencies, spec.required_ruby_version.satisfied_by?(Gem::Version.new("4.1.0"))]
    assert_equal ["cookbook"], FixtureGems.spec("ledger-1.0.0.gem").dependencies.map(&:name)
  end

  private def spec_facts(spec)
    [spec.full_name, spec.platform.to_s, spec.required_ruby_version.to_s, spec.dependencies.map(&:to_s).sort, spec.extensions, spec.files.sort]
  end

  # Each file's path and contents in the .gem file at +path+.
  private def files(path)
    contents = {}
    File.open(path, "rb") do |io|
      Gem::Package::TarReader.new(io).each do |entry|
        next unless entry.full_name == "data.tar.gz"

        Zlib::GzipReader.wrap(entry) do |gz|
          Gem::Package::TarReader.new(gz).each { |file| contents[file.full_name] = file.read if file.file? }
        end
      end
    end
    contents
  end
end
