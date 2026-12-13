# frozen_string_literal: true

require_relative "test_helper"
require "open3"

# What a macOS app's carried libraries do with run paths
# (Fledge::CarriedLibraries): the search for a listed library follows the
# run paths the gems' files came with, since the developer's computer is
# where the library is, and everything after it uses the files as the app
# holds them, with the run paths of other computers taken out
# (Fledge::RunPaths). The files are bundles and a dylib that Xcode's clang
# links, placed in a folder that stands for this computer's root, as the
# rest of the carried-libraries tests do.
class CarriedLibrariesRunPathsTest < Minitest::Test
  PREFIX = "/opt/prefix/lib"
  NAME = "libpunct.1.dylib"

  def setup
    TestReaders.need(self, :macho)
    skip "clang, install_name_tool, and codesign come with a Mac's Xcode command line tools" unless %w[clang install_name_tool codesign].all? { |tool| tool_here?(tool) }
    @root = Dir.mktmpdir
    @work = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf([@root, @work].compact)
  end

  def tool_here?(tool)
    ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? { |folder| File.executable?(File.join(folder, tool)) }
  end

  def clang(name, *flags)
    source = File.join(@work, "#{name}.c")
    output = File.join(@work, name)
    File.write(source, "void fixture_#{name.delete('.')}(void) {}\n")
    text, status = Open3.capture2e("clang", "-mmacosx-version-min=14.0", *flags, source, "-o", output)
    raise text unless status.success?

    File.binread(output)
  end

  def readers
    TestReaders.all
  end

  # A gem's bundle that needs libpunct by @rpath, with +rpaths+.
  def gem_file(*rpaths)
    clang("gem.bundle", "-bundle", *rpaths.map { |rpath| "-Wl,-rpath,#{rpath}" }, File.join(@work, "punct.dylib"))
  end

  # Where libpunct is on the stand-in computer, with its own run path to
  # a folder of that computer.
  def install_library
    File.binwrite(File.join(@work, "punct.dylib"), clang("punct.dylib", "-dynamiclib", "-install_name", "@rpath/#{NAME}"))
    full = File.join(@root, PREFIX, NAME)
    FileUtils.mkdir_p(File.dirname(full))
    File.binwrite(full, clang("copy.dylib", "-dynamiclib", "-install_name", "@rpath/#{NAME}", "-Wl,-rpath,/opt/prefix/other", "-Wl,-rpath,@loader_path/sibling"))
  end

  def run_paths(content)
    Fledge::Binary.parse({ "file" => content }, readers:).fetch("file").rpaths
  end

  def test_the_search_follows_the_run_paths_the_gem_came_with_and_the_app_ships_the_file_without_them
    install_library
    came = gem_file(PREFIX, "@executable_path/../lib")
    cleaner = Fledge::RunPaths.new(readers:, os: "darwin")
    shipped = cleaner.clean("lib/xml/xml.bundle" => came)
    assert_empty run_paths(shipped.fetch("lib/xml/xml.bundle")), "the premise: nothing of the gem's run paths ships"

    plan = Fledge::CarriedLibraries.new([NAME], files: shipped, originals: { "lib/xml/xml.bundle" => came }, run_paths: cleaner,
      platform: Fledge::Platform.find("arm64-darwin"), readers:, root: @root)

    assert_empty plan.problems
    assert_equal({ NAME => File.join(PREFIX, NAME) }, plan.sources)
    files = plan.files
    assert_equal ["@loader_path/../carried/#{NAME}"], Fledge::Binary.parse({ "file" => files.fetch("lib/xml/xml.bundle") }, readers:).fetch("file").needed.grep(/punct/)
    assert_empty run_paths(files.fetch("lib/xml/xml.bundle"))
    assert_equal ["@loader_path/sibling"], run_paths(files.fetch("lib/carried/#{NAME}")), "the copy keeps only the run path relative to it"
  end

  def test_a_library_only_a_removed_run_path_reaches_is_not_found_when_the_gem_came_without_it
    install_library
    plan = Fledge::CarriedLibraries.new([NAME], files: { "lib/xml/xml.bundle" => gem_file }, run_paths: Fledge::RunPaths.new(readers:, os: "darwin"),
      platform: Fledge::Platform.find("arm64-darwin"), readers:, root: @root)

    assert_equal 1, plan.problems.size
    assert_includes plan.problems.first, "none of the run paths dyld would search for it on this computer (it has none)"
  end
end
