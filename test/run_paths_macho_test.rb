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

  # A universal file of +parts+ (run paths by processor, each linked as
  # a thin file) joined with lipo, signed as codesign signs it.
  def universal(parts)
    thin = parts.map do |arch, rpaths|
      path = File.join(@dir, "#{arch}.bundle")
      File.write(File.join(@dir, "gem.c"), "void fixture(void) {}\n")
      output, status = Open3.capture2e("clang", "-arch", arch, "-bundle", File.join(@dir, "gem.c"), *rpaths.map { |rpath| "-Wl,-rpath,#{rpath}" }, "-o", path)
      raise output unless status.success?

      path
    end
    path = File.join(@dir, "universal.bundle")
    output, status = Open3.capture2e("lipo", "-create", *thin, "-output", path)
    raise output unless status.success?

    File.binread(path)
  end

  # The run paths of each part of the universal file +content+.
  def parts_run_paths(content)
    path = File.join(@dir, "cleaned.bundle")
    File.binwrite(path, content)
    Fledge::UniversalFile.split(content, name: "cleaned.bundle").transform_values { |thin| run_paths(thin) }.tap do
      _, status = Open3.capture2e("codesign", "--verify", "--strict", path)
      assert_predicate status, :success?, "the universal file is signed"
    end
  end

  # A part that lacks a run path another lists made install_name_tool
  # fail, which stopped the build.
  def test_each_part_of_a_universal_file_loses_its_own_run_paths
    differing = universal("arm64" => ["/abs/one", "@loader_path/ok"], "x86_64" => ["/other/abs", "@loader_path/ok"])
    tool = cleaner

    cleaned = tool.clean("differing.bundle" => differing).fetch("differing.bundle")

    assert_equal({ "arm64" => ["@loader_path/ok"], "x86_64" => ["@loader_path/ok"] }, parts_run_paths(cleaned))
    assert_equal ["/abs/one", "/other/abs"], tool.removed(differing).sort
  end

  # The part for another processor than the computer's kept what it
  # listed beyond the other's, since only the computer's was read.
  def test_a_run_path_only_the_part_for_another_processor_lists_goes_too
    extra = universal("arm64" => ["/abs/one"], "x86_64" => ["/abs/one", "/Users/builder/secret", "@loader_path/ok"])

    cleaned = cleaner.clean("extra.bundle" => extra).fetch("extra.bundle")

    assert_equal({ "arm64" => [], "x86_64" => ["@loader_path/ok"] }, parts_run_paths(cleaned))
  end

  def test_a_universal_file_with_nothing_to_take_out_ships_as_it_is
    given = Fledge::Entry.file("lib/u.bundle", universal("arm64" => ["@loader_path/ok"], "x86_64" => ["@loader_path/ok"]))

    assert_equal [given], cleaner.relative([given])
  end

  # A reader that recognizes no file, as one does for a part it cannot
  # read.
  NoPartRead = Object.new
  def NoPartRead.read(*) = {}

  def test_a_part_of_a_universal_file_that_cannot_be_read_is_an_error_that_says_it_could_not_read_it
    given = universal("arm64" => ["/abs/one"], "x86_64" => ["/abs/one"])

    error = assert_raises(Fledge::Error) { Fledge::RunPaths.new(readers: NoPartRead, os: "darwin").clean("lib/u.bundle" => given) }

    assert_equal "lib/u.bundle is a Mach-O file that Fledge could not read to take other computers' folders out of its run paths.", error.message
  end
end
