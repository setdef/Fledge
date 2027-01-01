# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/gems"
require "fledge/native_build"

# What Fledge::NativeBuild makes of what a build left, with a stand-in for
# the Ruby that compiles.
class NativeBuildComputerTest < Minitest::Test
  # A gem as a lockfile names it.
  Locked = Data.define(:name) do
    def to_s = "#{name}-1.0.0"
  end

  # What compiles: leaves a program for Linux in the gem's folder, as
  # sqlite3's build leaves SQLite's shell, and in its extensions folder.
  Compiles = Data.define(:home) do
    def name = "a stand-in"

    def check(_packages) = nil

    def run(_jobs)
      folders = %w[gem extensions].map { |folder| File.join(home, folder) }
      folders.each do |folder|
        FileUtils.mkdir_p(File.join(folder, "bin"))
        File.binwrite(File.join(folder, "bin", "shell"), Binaries.elf)
      end
      cargo(File.join(folders.first, "target"))
      [{ "gem_dir" => folders.first, "extension_dir" => folders.last, "sought" => [] }]
    end

    # A library that a build script made for a crate, in Cargo's folder.
    def cargo(target)
      FileUtils.mkdir_p(File.join(target, "release", "deps"))
      File.write(File.join(target, ".rustc_info.json"), "{}")
      File.binwrite(File.join(target, "release", "deps", "libhelper.so"), Binaries.elf)
    end
  end

  # The runtimes, of which a build asks the oldest Linux alone.
  class Runtimes
    def linux_floor(_platform) = nil
  end

  def setup
    @dir = File.realpath(Dir.mktmpdir)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # The entries that ship of what a build for x86_64-linux on +computer+ leaves.
  def shipped(computer)
    gem = Locked.new("shelled")
    package = Fledge::GemPackage.new(FakeGem.build(@dir, gem.name, "1.0.0", extensions: ["ext/extconf.rb"], files: { "ext/extconf.rb" => "" }).path)
    build = Fledge::NativeBuild.new(platform: Fledge::Platform.find("x86_64-linux"), computer: Fledge::Platform.find(computer),
      runtimes: Runtimes.new, work: @dir, log: StringIO.new, ruby: Compiles.new(File.join(@dir, computer)))
    compiled = build.call({ gem => package }, build_args: {}).fetch(gem)
    [*compiled.built, *compiled.extensions]
  end

  # The modes of the programs that a build on +computer+ leaves.
  def modes(computer)
    shipped(computer).select { |entry| entry.path == "bin/shell" }.map(&:mode)
  end

  # What is asked, before any gem compiles, of the gems that do: +asked+ gets them.
  Refuses = Data.define(:home, :asked) do
    def check(packages)
      asked.concat(packages.keys.map(&:name))
      raise Fledge::Error, "not here"
    end
  end

  # A gem that is kept compiled gets compiled all the same when another
  # needs it.
  def test_the_computer_is_asked_about_every_gem_that_gets_compiled
    extension = { extensions: ["ext/extconf.rb"], files: { "ext/extconf.rb" => "" } }
    gems = { "kept" => extension, "unneeded" => extension, "plain" => {}, "wanted" => extension.merge(dependencies: { "kept" => ">= 0", "plain" => ">= 0" }) }
    packages = gems.to_h { |name, options| [Locked.new(name), Fledge::GemPackage.new(FakeGem.build(@dir, name, "1.0.0", **options).path)] }
    ruby = Refuses.new(@dir, [])
    build = Fledge::NativeBuild.new(platform: Fledge::Platform.find("x86_64-linux"), runtimes: Runtimes.new, work: @dir, log: StringIO.new, ruby:)

    assert_raises(Fledge::Error) { build.call(packages, build_args: {}, only: [Locked.new("wanted")]) }
    assert_equal %w[kept wanted], ruby.asked
  end

  # A Windows disk doesn't record that a file is executable.
  def test_a_program_for_linux_that_a_windows_computer_built_is_executable
    assert_equal [0o755, 0o755], modes("x64-mingw-ucrt")
    assert_equal [0o644, 0o644], modes("aarch64-linux")
  end

  # Built for the app's platform, one folder of Cargo's has what it built for
  # the app too.
  def test_what_cargo_built_for_a_computer_of_another_platform_stays_out
    library = "target/release/deps/libhelper.so"

    refute_includes shipped("aarch64-linux").map(&:path), library
    assert_includes shipped("x86_64-linux").map(&:path), library
  end
end
