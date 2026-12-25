# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/git_repos"
require_relative "../tasks/app_downloads"
require "stringio"

# What a build of Fledge's app takes from servers (tasks/app_downloads.rb),
# for gems written for each test: a gem of a repository no server holds,
# cached as Bundler caches one, and a Rust gem.
class AppDownloadsTest < Minitest::Test
  URI = "https://git.fledge.invalid/Ferry.git"

  # A gem as Bundler describes one, and its git source: what AppDownloads
  # reads of them.
  Spec = Data.define(:name, :version, :source, :extensions, :full_gem_path)
  Source = Data.define(:uri, :revision, :cache_path)

  def setup
    @dir = File.realpath(Dir.mktmpdir)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Bundler's cache of a repository: a shallow bare clone holding the locked
  # revision, an annotated tag, under a ref of its own. The repository it
  # was cloned from is gone. Returns the source that names it.
  def cached_source
    origin, = FakeRepo.write(@dir, "origin", gems: { "ferry" => { "lib/ferry.rb" => "FERRY = 1\n" } })
    identity = %w[-c user.name=Fledge -c user.email=fledge@example.com]
    FakeRepo.git(origin, *identity, "commit", "--quiet", "--allow-empty", "-m", "Release")
    FakeRepo.git(origin, *identity, "tag", "--annotate", "-m", "v1", "v1")
    revision = FakeRepo.git(origin, "rev-parse", "v1").strip
    cache = File.join(@dir, "cache.git")
    FakeRepo.git(@dir, "init", "--quiet", "--bare", cache)
    FakeRepo.git(cache, "fetch", "--quiet", "--depth", "1", "file://#{origin}", "+refs/tags/v1:refs/#{revision}-sha")
    FileUtils.rm_rf(origin)
    Source.new(uri: URI, revision:, cache_path: cache)
  end

  def spec(source, extensions: [])
    Spec.new(name: "ferry", version: "1.0", source:, extensions:, full_gem_path: File.join(@dir, "ferry"))
  end

  def test_offline_git_gets_a_locked_revision_from_bundlers_cache
    source = cached_source
    gem = Fledge::GitGem.new(name: "ferry", version: "1.0", uri: URI, revision: source.revision, glob: "gems/*/*.gemspec", ref: nil, submodules: false)
    work = File.join(@dir, "work")

    checkout = AppDownloads.new(gems: [spec(source)]).offline(File.join(@dir, "repositories")) do
      Fledge::GitCheckout.new(cache: File.join(work, "cache"), work:).checkout(gem)
    end

    assert_equal "FERRY = 1\n", File.read(File.join(checkout, "gems", "ferry", "lib", "ferry.rb"))
  end

  def test_offline_neither_git_nor_cargo_reaches_a_server_and_the_environment_is_put_back
    before = ENV.to_h
    inside = AppDownloads.new(gems: []).offline(File.join(@dir, "repositories")) { ENV.to_h }

    assert_equal %w[file true], inside.values_at("GIT_ALLOW_PROTOCOL", "CARGO_NET_OFFLINE")
    assert_equal before, ENV.to_h
  end

  def test_fetch_downloads_the_crates_of_each_rust_extension
    FileUtils.mkdir_p(File.join(@dir, "ferry", "ext", "ferry"))
    File.write(File.join(@dir, "ferry", "ext", "ferry", "Cargo.toml"), "")
    ran = [] # : Array[Array[String]]
    log = StringIO.new

    AppDownloads.new(gems: [spec(nil, extensions: ["ext/ferry/extconf.rb"])], run: -> (*command) { ran << command }, log:).fetch

    assert_equal [["cargo", "fetch", "--locked", "--manifest-path", File.join(@dir, "ferry", "ext/ferry", "Cargo.toml")]], ran
    assert_equal "Fetching the crates of ferry 1.0\n", log.string
  end
end
