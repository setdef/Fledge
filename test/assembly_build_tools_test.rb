# frozen_string_literal: true

require "tmpdir"
require_relative "test_helper"

# What build-tools puts in an app's tools folder (Fledge::Assembly::BuildTools)
# and what it leaves out: NSIS only for an app on the opt-in runtime
# (ADR 111), since its makensis holds LZMA's compressor.
class AssemblyBuildToolsTest < Minitest::Test
  Tree = Struct.new(:tools, :folder) do
    def launcher(name) = File.join(folder, name)
  end

  def setup
    @dir = Dir.mktmpdir("fledge-build-tools")
    @tools = File.join(@dir, "tools")
    FileUtils.mkdir_p([File.join(@tools, "nsis"), File.join(@dir, "launchers")])
    %w[rcedit.exe llvm-readobj.exe].each { |name| File.write(File.join(@tools, name), name) }
    File.write(File.join(@tools, "nsis", "makensis.exe"), "nsis")
    [Fledge::Assembly::LAUNCHER, Fledge::Assembly::WINDOWED_LAUNCHER].each { |name| File.write(File.join(@dir, "launchers", name), name) }
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def copied(platform, opt_in:)
    into = Dir.mktmpdir("copy", @dir)
    Fledge::Assembly::BuildTools.new(Tree.new(@tools, File.join(@dir, "launchers")), platform: Fledge::Platform.find(platform), opt_in:).copy_into(into)
    Dir.children(File.join(into, "tools")).sort
  end

  # --from an app with Fledge in its tools folder gets Fledge from the
  # build, not the old app's folder of it.
  def test_the_fledge_of_the_app_built_from_is_left_out
    FileUtils.mkdir_p(File.join(@tools, "fledge"))

    assert_equal [*launchers, "rcedit.exe"].sort, copied("x64-mingw-ucrt", opt_in: false)
  end

  def launchers = [Fledge::Assembly::LAUNCHER, Fledge::Assembly::WINDOWED_LAUNCHER]

  def test_a_default_windows_app_has_no_nsis
    assert_equal [*launchers, "rcedit.exe"].sort, copied("x64-mingw-ucrt", opt_in: false)
  end

  def test_an_opt_in_windows_app_has_nsis
    assert_equal [*launchers, "nsis", "rcedit.exe"].sort, copied("x64-mingw-ucrt", opt_in: true)
  end

  def test_only_windows_has_nsis_to_leave_out
    assert_equal %w[nsis], Fledge::Assembly::BuildTools.unless_opt_in(Fledge::Platform.find("x64-mingw-ucrt"), false)
    assert_empty Fledge::Assembly::BuildTools.unless_opt_in(Fledge::Platform.find("x64-mingw-ucrt"), true)
    assert_empty Fledge::Assembly::BuildTools.unless_opt_in(Fledge::Platform.find("x86_64-linux"), false)
  end

  # A tool that only makes an app may be under a license Outfit rules
  # "opt-in only" in a default runtime (runtime/licenses.yml's tool_only),
  # because no default app contains it, so no default app may.
  def test_a_default_app_leaves_out_every_tool_the_map_says_only_makes_an_app
    map = YAML.safe_load_file(File.expand_path("../runtime/licenses.yml", __dir__))
    tools = map.fetch("components").select { |entry| entry["tool_only"] }

    refute_empty tools
    tools.each do |entry|
      folders = Array(entry.fetch("files")).map { |pattern| pattern[%r{\Atools/([^/*]+)}, 1] }
      entry.fetch("platforms").each do |name|
        left = Fledge::Assembly::BuildTools.unless_opt_in(Fledge::Platform.find(name), false) + Fledge::Assembly::BuildTools::LEFT_OUT
        assert_empty folders - left, "#{entry.fetch('id')} is a tool only for fledge build, so a default app on #{name} must leave out #{folders - left}"
      end
    end
  end
end
