# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/gems"

# What Fledge::NativeBuild leaves in the RUNPATH and RPATH of the ELF
# files a gem's build wrote: mkmf adds the runtime's own library folder
# to each extension, a folder of the computer that built it, which the
# app must not ship. The files are real ELF files (test/support/
# binaries.rb) and this test reads them back as the app's tools do.
class RunPathsTest < Minitest::Test
  RunPaths = Fledge::RunPaths
  LINUX = Fledge::Platform.find("x86_64-linux")

  def setup
    TestReaders.need(self, :elf)
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def cleaner
    RunPaths.new(readers: TestReaders.all, os: "linux")
  end

  def entries(files)
    files.map { |path, content| Fledge::Entry.file(path, content) }
  end

  # The run paths of each file in +entries+, as the build's own reader
  # reads them.
  def run_paths(entries)
    files = entries.to_h { |entry| [entry.path, entry.content.to_s] }
    Fledge::Binary.parse(files, readers: TestReaders.all).transform_values(&:rpaths)
  end

  def test_an_absolute_run_path_goes_and_one_relative_to_the_file_stays
    cleaned = cleaner.relative(entries(
      "lib/a.so" => Binaries.elf(needed: ["libc.so.6", "libxml2.so.2"], runpath: "$ORIGIN/../tmp/installdir/lib:/opt/xml/lib"),
      "lib/b.so" => Binaries.elf(needed: ["libc.so.6"], runpath: "/opt/xml/lib:${ORIGIN}/../lib"),
    ))

    assert_equal({ "lib/a.so" => ["$ORIGIN/../tmp/installdir/lib"], "lib/b.so" => ["${ORIGIN}/../lib"] }, run_paths(cleaned))
  end

  def test_the_older_rpath_is_cleaned_as_the_runpath_is
    cleaned = cleaner.relative(entries("lib/a.so" => Binaries.elf(needed: ["libc.so.6"], rpath: "/opt/xml/lib:$ORIGIN/../lib")))

    assert_equal({ "lib/a.so" => ["$ORIGIN/../lib"] }, run_paths(cleaned))
  end

  # PatchELF cannot remove the tag, so the file keeps the one folder that
  # is its own.
  def test_a_file_whose_every_run_path_is_absolute_keeps_its_own_folder
    cleaned = cleaner.relative(entries("lib/a.so" => Binaries.elf(needed: ["libc.so.6"], runpath: "/opt/xml/lib")))

    assert_equal({ "lib/a.so" => ["$ORIGIN"] }, run_paths(cleaned))
  end

  def test_the_cleaned_file_is_still_the_same_shared_object
    cleaned = cleaner.relative(entries("lib/a.so" => Binaries.elf(needed: ["libc.so.6"], runpath: "/opt/xml/lib:${ORIGIN}/../lib")))
    files = cleaned.to_h { |entry| [entry.path, entry.content.to_s] }

    assert_equal %w[libc.so.6], Fledge::Binary.parse(files, readers: TestReaders.all).fetch("lib/a.so").needed
    assert_equal 0o644, cleaned.first.mode
  end

  def test_files_with_nothing_to_clean_are_returned_as_they_are
    given = entries(
      "lib/relative.so" => Binaries.elf(needed: ["libc.so.6"], runpath: "$ORIGIN/../lib"),
      "lib/none.so" => Binaries.elf(needed: ["libc.so.6"]),
      "lib/a.rb" => "puts 1\n",
      "lib/mach.bundle" => Binaries.macho,
    )

    assert_equal given, cleaner.relative(given)
  end

  def test_a_link_or_a_folder_is_returned_as_it_is
    given = [Fledge::Entry.directory("lib"), Fledge::Entry.symlink("lib/a.so", "b.so")]

    assert_equal given, cleaner.relative(given)
  end

  def test_an_elf_file_that_cannot_be_read_is_an_error_naming_it
    error = assert_raises(Fledge::Error) { cleaner.relative(entries("lib/broken.so" => "\x7FELF".b)) }

    assert_includes error.message, "lib/broken.so"
  end

  # patchelf follows a file's counts and offsets wherever they lead, so a
  # file is read, which bounds them, before patchelf is asked to.
  def test_a_damaged_elf_file_is_refused_before_patchelf_is_asked_to_follow_it
    content = Binaries.elf(needed: ["libc.so.6"], runpath: "/opt/xml/lib")
    content[56, 2] = [0xfffe].pack("v")

    error = assert_raises(Fledge::Error) { cleaner.relative(entries("lib/broken.so" => content)) }

    assert_equal "lib/broken.so is a damaged ELF file: its program headers lie past its end", error.message
  end

  def test_clean_answers_bytes_by_path_and_says_what_it_took_out
    content = Binaries.elf(needed: ["libc.so.6"], runpath: "/opt/xml/lib:${ORIGIN}/../lib")
    run_paths = cleaner
    cleaned = run_paths.clean("lib/a.so" => content, "lib/b.so" => content, "lib/a.rb" => "puts 1\n")

    assert_equal ["${ORIGIN}/../lib"], Fledge::Binary.parse(cleaned.slice("lib/a.so"), readers: TestReaders.all).fetch("lib/a.so").rpaths
    assert_same cleaned.fetch("lib/a.so"), cleaned.fetch("lib/b.so"), "a file's bytes are edited once, whichever path asks"
    assert_equal "puts 1\n", cleaned.fetch("lib/a.rb")
    assert_equal ["/opt/xml/lib"], run_paths.removed(content)
    assert_empty run_paths.removed("puts 1\n")
    assert_empty run_paths.removed(Binaries.elf(needed: ["libc.so.6"]))
  end
end
