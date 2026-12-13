# frozen_string_literal: true

require_relative "test_helper"
require "open3"

# What Fledge::RunPaths leaves in the LC_RPATH commands of the Mach-O
# files an app's gems carry: a run path relative to the file
# (@loader_path) stays, and every other goes, @executable_path and a
# path of the computer that built the file included. The files are
# bundles that Xcode's clang links with the run paths a test asks for,
# as a gem's build does, so the test needs a Mac's Xcode tools.
class RunPathsMachOTest < Minitest::Test
  def setup
    TestReaders.need(self, :macho)
    skip "clang, install_name_tool, and codesign come with a Mac's Xcode command line tools" unless %w[clang install_name_tool codesign].all? { |tool| tool_here?(tool) }
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
  end

  def tool_here?(tool)
    ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? { |folder| File.executable?(File.join(folder, tool)) }
  end

  # A bundle with +rpaths+ as its run paths, in order, signed as clang
  # signs what it links.
  def macho(*rpaths)
    source = File.join(@dir, "gem.c")
    path = File.join(@dir, "gem.bundle")
    File.write(source, "void fixture(void) {}\n")
    output, status = Open3.capture2e("clang", "-bundle", source, *rpaths.map { |rpath| "-Wl,-rpath,#{rpath}" }, "-o", path)
    raise output unless status.success?

    File.binread(path)
  end

  def cleaner
    Fledge::RunPaths.new(readers: TestReaders.all, os: "darwin")
  end

  def run_paths(content)
    Fledge::Binary.parse({ "file" => content }, readers: TestReaders.all).fetch("file").rpaths
  end

  def test_only_run_paths_relative_to_the_file_stay_and_they_stay_in_order
    given = macho("/opt/homebrew/lib", "@loader_path/../ports/lib", "@executable_path/../lib", "../lib", "@loader_path", "@rpath/x")
    tool = cleaner
    cleaned = tool.clean("lib/gem.bundle" => given).fetch("lib/gem.bundle")

    assert_equal ["@loader_path/../ports/lib", "@loader_path"], run_paths(cleaned)
    assert_equal ["/opt/homebrew/lib", "@executable_path/../lib", "../lib", "@rpath/x"], tool.removed(given)
  end

  def test_a_file_with_no_run_path_left_has_none
    cleaned = cleaner.clean("lib/gem.bundle" => macho("/opt/homebrew/lib")).fetch("lib/gem.bundle")

    assert_empty run_paths(cleaned)
  end

  def test_the_cleaned_file_is_signed_and_still_names_what_it_loaded
    cleaned = cleaner.clean("lib/gem.bundle" => macho("/opt/homebrew/lib")).fetch("lib/gem.bundle")
    path = File.join(@dir, "cleaned.bundle")
    File.binwrite(path, cleaned)

    _, status = Open3.capture2e("codesign", "--verify", "--strict", path)
    assert_predicate status, :success?
    assert_equal Fledge::Binary.parse({ "file" => macho }, readers: TestReaders.all).fetch("file").needed,
      Fledge::Binary.parse({ "file" => cleaned }, readers: TestReaders.all).fetch("file").needed
  end

  def test_files_with_nothing_to_take_out_ship_as_they_are
    relative = macho("@loader_path/../lib")
    none = macho
    given = [Fledge::Entry.file("lib/a.bundle", relative), Fledge::Entry.file("lib/b.bundle", none), Fledge::Entry.file("lib/c.rb", "puts 1\n")]

    assert_equal given, cleaner.relative(given)
  end

  def test_a_file_that_cannot_be_read_is_an_error_naming_it
    error = assert_raises(Fledge::Error) do
      cleaner.clean("lib/gem.bundle" => "\xCF\xFA\xED\xFE".b + ("junk" * 100))
    end

    assert_includes error.message, "lib/gem.bundle"
  end
end
