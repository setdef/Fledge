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

    def check = nil

    def run(_jobs)
      folders = %w[gem extensions].map { |folder| File.join(home, folder) }
      folders.each do |folder|
        FileUtils.mkdir_p(File.join(folder, "bin"))
        File.binwrite(File.join(folder, "bin", "shell"), Binaries.elf)
      end
      [{ "gem_dir" => folders.first, "extension_dir" => folders.last, "sought" => [] }]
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

  # The modes of the programs that a build on +computer+ leaves.
  def modes(computer)
    gem = Locked.new("shelled")
    package = Fledge::GemPackage.new(FakeGem.build(@dir, gem.name, "1.0.0", extensions: ["ext/extconf.rb"], files: { "ext/extconf.rb" => "" }).path)
    build = Fledge::NativeBuild.new(platform: Fledge::Platform.find("x86_64-linux"), computer: Fledge::Platform.find(computer),
      runtimes: Runtimes.new, work: @dir, log: StringIO.new, ruby: Compiles.new(File.join(@dir, computer)))
    compiled = build.call({ gem => package }, build_args: {}).fetch(gem)
    [*compiled.built, *compiled.extensions].select { |entry| entry.path == "bin/shell" }.map(&:mode)
  end

  # A Windows disk doesn't record that a file is executable.
  def test_a_program_for_linux_that_a_windows_computer_built_is_executable
    assert_equal [0o755, 0o755], modes("x64-mingw-ucrt")
    assert_equal [0o644, 0o644], modes("aarch64-linux")
  end
end
