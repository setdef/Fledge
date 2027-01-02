# frozen_string_literal: true

require_relative "../test_helper"
require "open3"
require "rubygems/package"

# The programs of examples/engine, run by this Ruby. main.rb has this Ruby's
# Bundler in place of the engine's fledge, which builds nothing here.
# The engine's Gemfile.lock has a published SHA-256 that its .gem file doesn't,
# as in a signed Mac app.
class EngineExampleTest < Minitest::Test
  ENGINE = File.join(File.expand_path("../..", __dir__), "examples", "engine")

  PUBLISHED = { "erb (6.1.0)" => "e" * 64, "page (1.0.0)" => "a" * 64 }.freeze

  # Stands in for fledge: runs Bundler as fledge bundle does, with its gems in
  # the cache, and writes each command to the file CALLS names. STOP ends the
  # script as soon as Bundler has, as a kill would.
  FLEDGE = <<~'RUBY'
    require "fileutils"
    require "tmpdir"
    require "rubygems/package"

    gem_file = ENV.fetch("ENGINE_GEM")
    spec = Gem::Package.new(gem_file).spec
    spec.define_singleton_method(:cache_file) { gem_file }
    Gem.define_singleton_method(:loaded_specs) { { spec.name => spec } }

    module Kernel
      alias_method :real_system, :system

      private def system(*words, **options)
        env = words.first.is_a?(Hash) ? words.shift : {}
        return true unless words[1] == "bundle"

        File.write(ENV.fetch("CALLS"), "#{words.drop(2).join(' ')}\n", mode: "a")
        env = env.merge("BUNDLE_PATH" => File.join(env.fetch("XDG_CACHE_HOME"), "gems"))
        done = real_system(env, Gem.ruby, "-S", "bundle", *words.drop(2), **options)
        exit!(1) if ENV["STOP"]
        done
      end
    end
  RUBY

  def setup
    @dir = Dir.mktmpdir
    @game = File.join(@dir, "game")
    FileUtils.mkdir_p([@game, File.join(@dir, "engine", "app")])
    File.write(File.join(@dir, "fledge.rb"), FLEDGE)
    FileUtils.cp(File.join(ENGINE, "main.rb"), File.join(@dir, "engine", "app"))
    File.write(File.join(@dir, "engine", "app", "Gemfile.lock"), "CHECKSUMS\n#{PUBLISHED.map { |gem, sum| "  #{gem} sha256=#{sum}\n" }.join}")
    write_gem
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Ruby has no .gem file of a default gem, such as erb, which irb depends on.
  def test_the_script_locks_an_engines_gem_that_depends_on_a_default_gem
    play

    assert_equal published, sums
    play
    assert_equal ["install --local --no-cache"], calls
  end

  def test_the_script_locks_again_after_a_run_that_ended_between_bundler_and_the_checksums
    _, status = run_script("STOP" => "1")
    refute_predicate status, :success?
    refute_equal published, sums

    play

    assert_equal published, sums
    assert_equal 2, calls.size
  end

  def test_the_script_keeps_a_platform_that_a_person_added_to_the_lockfile
    play
    File.write(lockfile, File.read(lockfile).sub("PLATFORMS\n", "PLATFORMS\n  s390x-linux\n"))
    File.utime(Time.now + 2, Time.now + 2, File.join(@game, "Gemfile"))

    play

    assert_includes File.read(lockfile), "\n  s390x-linux\n"
    assert_equal published, sums
    assert_equal 2, calls.size
  end

  def test_the_script_puts_the_engines_downloads_where_the_persons_cache_lacks_them
    { "v1/SHA256SUMS" => "sums", "kit.tar.gz" => "kit" }.each { |path, text| write(File.join(@dir, "engine", "app", "downloads", path), text) }
    write(File.join(@dir, "cache", "fledge", "runtimes", "kit.tar.gz"), "the person's")

    play

    assert_equal ["sums", "the person's"], %w[v1/SHA256SUMS kit.tar.gz].map { |path| File.read(File.join(@dir, "cache", "fledge", "runtimes", path)) }
  end

  def test_a_game_plays_in_its_folder_and_its_status_is_the_programs
    write(File.join(@game, "main.rb"), "puts Dir.children('.')\nexit 3\n")

    output, status = Open3.capture2e(Gem.ruby, File.join(ENGINE, "play.rb"), @game)

    assert_equal ["main.rb\n", 3], [output.delete("\r"), status.exitstatus]
  end

  private def write(path, text)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  private def play
    output, status = run_script

    assert_predicate status, :success?, output
  end

  private def run_script(extra = {})
    env = {
      "BUNDLE_GEMFILE" => nil,
      "BUNDLE_APP_CONFIG" => nil,
      "BUNDLE_PATH" => nil,
      "BUNDLE_FROZEN" => nil,
      "ENGINE_GEM" => File.join(@dir, "page-1.0.0.gem"),
      "CALLS" => File.join(@dir, "calls"),
      "XDG_CACHE_HOME" => File.join(@dir, "cache"),
    }
    Bundler.with_unbundled_env do
      Open3.capture2e(env.merge(extra), Gem.ruby, "-r", File.join(@dir, "fledge.rb"), File.join(@dir, "engine", "app", "main.rb"),
        @game, File.join(@dir, "games"))
    end
  end

  private def lockfile = File.join(@game, "Gemfile.lock")

  private def calls = File.readlines(File.join(@dir, "calls"), chomp: true)

  private def published = PUBLISHED.map { |gem, sum| "  #{gem} sha256=#{sum}" }

  private def sums = File.read(lockfile)[/^CHECKSUMS\n((?:  .*\n)*)/, 1].lines(chomp: true).reject { |line| line.start_with?("  bundler ") }

  private def write_gem
    spec = Gem::Specification.new("page", "1.0.0") do |gem|
      gem.summary = "A page"
      gem.authors = ["Ada"]
      gem.add_dependency("erb")
    end
    Gem::DefaultUserInteraction.use_ui(Gem::SilentUI.new) { Dir.chdir(@dir) { Gem::Package.build(spec, true) } }
  end
end
