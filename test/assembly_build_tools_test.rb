# frozen_string_literal: true

require "tmpdir"
require_relative "test_helper"

# What build-tools puts in an app's tools folder (Fledge::Assembly::BuildTools)
# and what it leaves out: NSIS only for an app on the opt-in runtime
# (ADR 111), since its makensis holds LZMA's compressor.
class AssemblyBuildToolsTest < Minitest::Test
  Tree = Struct.new(:tools, :folder) do
    def launcher(name) = File.join(folder, name)

    def launcher_entry(name) = Fledge::Entry.file(name, "", mode: (name == Fledge::Assembly::LAUNCHER) ? 0o755 : 0o700)

    def tool_entries
      %w[nsis nsis/makensis.exe nsis-notes stamp.exe llvm-readobj.exe].map do |path|
        Fledge::Entry.file("tools/#{path}", "", mode: 0o744)
      end
    end
  end

  def setup
    @dir = Dir.mktmpdir("fledge-build-tools")
    @tools = File.join(@dir, "tools")
    FileUtils.mkdir_p([File.join(@tools, "nsis"), File.join(@dir, "launchers")])
    %w[llvm-readobj.exe stamp.exe].each { |name| File.write(File.join(@tools, name), name) }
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

    assert_equal [*launchers, "stamp.exe"].sort, copied("x64-mingw-ucrt", opt_in: false)
  end

  def launchers = [Fledge::Assembly::LAUNCHER, Fledge::Assembly::WINDOWED_LAUNCHER]

  def test_a_default_windows_app_has_no_nsis
    assert_equal [*launchers, "stamp.exe"].sort, copied("x64-mingw-ucrt", opt_in: false)
  end

  def test_an_opt_in_windows_app_has_nsis
    assert_equal [*launchers, "nsis", "stamp.exe"].sort, copied("x64-mingw-ucrt", opt_in: true)
  end

  def noted(platform, opt_in: true)
    into = Dir.mktmpdir("copy", @dir)
    tree = Tree.new(@tools, File.join(@dir, "launchers"))
    Fledge::Assembly::BuildTools.new(tree, platform: Fledge::Platform.find(platform), opt_in:).copy_into(into).map { |entry| [entry.path, entry.mode] }
  end

  # The modes of what it copies are those the runtime gives, for the app's
  # archive, and only of what it copies.
  def test_it_returns_the_entries_of_what_it_copied_with_the_runtimes_modes
    launchers = [["tools/launcher.exe", 0o755], ["tools/launcherw.exe", 0o700]]
    stamp = ["tools/stamp.exe", 0o744]

    assert_equal [*launchers, ["tools/nsis", 0o744], ["tools/nsis/makensis.exe", 0o744], stamp], noted("x64-mingw-ucrt")
    assert_equal [*launchers, stamp], noted("x64-mingw-ucrt", opt_in: false)
  end

  def test_an_app_that_gets_no_tool_has_no_entry_and_no_tools_folder
    into = Dir.mktmpdir("copy", @dir)

    entries = Fledge::Assembly::BuildTools.new(Tree.new(nil, nil), platform: Fledge::Platform.find("x86_64-linux")).copy_into(into)

    assert_empty entries
    assert_empty Dir.children(into)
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
