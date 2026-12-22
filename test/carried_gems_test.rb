# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/carried_gems"

# CarriedGems, on a runtime that carries another version of fiddle than
# test/fixtures/ffi_phone locks.
class CarriedGemsTest < Minitest::Test
  FIXTURE = File.expand_path("fixtures/ffi_phone", __dir__)
  GEMS = "fledge-runtime/lib/ruby/gems/4.1.0"
  # What Fledge reads a runtime's Ruby from.
  RBCONFIG = <<~RUBY
    CONFIG["MAJOR"] = "4"
    CONFIG["MINOR"] = "1"
    CONFIG["TEENY"] = "0"
    CONFIG["PATCHLEVEL"] = "0"
    CONFIG["arch"] = "x86_64-linux"
  RUBY

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # A runtime archive that carries each of +gems+ (NAME-VERSION), with a
  # .gem in its cache for each of +cached+.
  private def runtime(gems, cached: gems)
    tree = File.join(@dir, "tree")
    FileUtils.rm_rf(tree)
    files = gems.map { |gem| "#{GEMS}/specifications/#{gem}.gemspec" } + cached.map { |gem| "#{GEMS}/cache/#{gem}.gem" }
    files.each { |file| write(tree, file, file) }
    write(tree, "fledge-runtime/lib/ruby/4.1.0/x86_64-linux/rbconfig.rb", RBCONFIG)
    archive = File.join(@dir, "runtime-#{gems.join('-')}.tar.gz")
    system(Fledge::Archive.tar, "-czf", archive, "-C", tree, "fledge-runtime", exception: true)
    archive
  end

  private def write(tree, file, text)
    FileUtils.mkdir_p(File.dirname(File.join(tree, file)))
    File.binwrite(File.join(tree, file), text)
  end

  def test_a_copy_is_locked_to_the_versions_and_checksums_the_runtime_carries
    runtime = runtime(["fiddle-9.9.9", "json-3.0.0"])
    before = File.binread(File.join(FIXTURE, "Gemfile.lock"))
    project = CarriedGems.fixture(FIXTURE, runtime:, into: File.join(@dir, "carried"))

    assert_equal File.join(@dir, "carried", "ffi_phone"), project
    lockfile = File.binread(File.join(project, "Gemfile.lock"))
    sha256 = Digest::SHA256.hexdigest("#{GEMS}/cache/fiddle-9.9.9.gem")
    assert_includes lockfile, "\n    fiddle (9.9.9)\n"
    assert_includes lockfile, "\n  fiddle (= 9.9.9)\n"
    assert_includes lockfile, "\n  fiddle (9.9.9) sha256=#{sha256}\n"
    refute_includes lockfile, "1.1.8"
    assert_includes File.read(File.join(project, "Gemfile")), 'gem "fiddle", "9.9.9"'
    assert_equal before, File.binread(File.join(FIXTURE, "Gemfile.lock"))
    assert_equal "9.9.9", CarriedGems.locked(project).fetch("fiddle")
  end

  def test_a_fixture_whose_gems_the_runtime_carries_as_locked_or_not_at_all_is_built_as_it_is
    [["fiddle-1.1.8"], ["json-3.0.0"]].each do |gems|
      assert_equal FIXTURE, CarriedGems.fixture(FIXTURE, runtime: runtime(gems), into: File.join(@dir, "carried"))
    end
    assert_equal FIXTURE, CarriedGems.fixture(FIXTURE, runtime: File.join(@dir, "none.tar.gz"), into: @dir)
    assert_equal @dir, CarriedGems.fixture(@dir, runtime: runtime(["fiddle-9.9.9"]), into: @dir), "a project with no lockfile"
  end

  def test_a_runtime_with_no_cached_gem_for_a_checksum_to_write_is_refused
    error = assert_raises(RuntimeError) { CarriedGems.fixture(FIXTURE, runtime: runtime(["fiddle-9.9.9"], cached: []), into: @dir) }

    assert_includes error.message, "keeps no fiddle-9.9.9.gem"
  end
end
