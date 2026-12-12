# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/gems"

# What Fledge::NativeBuild leaves in the RUNPATH and RPATH of the ELF
# files a gem's build wrote: mkmf adds the runtime's own library folder
# to each extension, a folder of the computer that built it, which the
# app must not ship. The files are real ELF files (test/support/
# binaries.rb) and this test reads them back as the app's tools do.
class NativeBuildRunPathsTest < Minitest::Test
  RunPaths = Fledge::NativeBuild::RunPaths
  LINUX = Fledge::Platform.find("x86_64-linux")

  def setup
    TestReaders.need(self, :elf)
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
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
    cleaned = RunPaths.relative(entries(
      "lib/a.so" => Binaries.elf(needed: ["libc.so.6", "libxml2.so.2"], runpath: "$ORIGIN/../tmp/installdir/lib:/opt/xml/lib"),
      "lib/b.so" => Binaries.elf(needed: ["libc.so.6"], runpath: "/opt/xml/lib:${ORIGIN}/../lib"),
    ))

    assert_equal({ "lib/a.so" => ["$ORIGIN/../tmp/installdir/lib"], "lib/b.so" => ["${ORIGIN}/../lib"] }, run_paths(cleaned))
  end

  def test_the_older_rpath_is_cleaned_as_the_runpath_is
    cleaned = RunPaths.relative(entries("lib/a.so" => Binaries.elf(needed: ["libc.so.6"], rpath: "/opt/xml/lib:$ORIGIN/../lib")))

    assert_equal({ "lib/a.so" => ["$ORIGIN/../lib"] }, run_paths(cleaned))
  end

  # PatchELF cannot remove the tag, so the file keeps the one folder that
  # is its own.
  def test_a_file_whose_every_run_path_is_absolute_keeps_its_own_folder
    cleaned = RunPaths.relative(entries("lib/a.so" => Binaries.elf(needed: ["libc.so.6"], runpath: "/opt/xml/lib")))

    assert_equal({ "lib/a.so" => ["$ORIGIN"] }, run_paths(cleaned))
  end

  def test_the_cleaned_file_is_still_the_same_shared_object
    cleaned = RunPaths.relative(entries("lib/a.so" => Binaries.elf(needed: ["libc.so.6"], runpath: "/opt/xml/lib:${ORIGIN}/../lib")))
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

    assert_equal given, RunPaths.relative(given)
  end

  def test_a_link_or_a_folder_is_returned_as_it_is
    given = [Fledge::Entry.directory("lib"), Fledge::Entry.symlink("lib/a.so", "b.so")]

    assert_equal given, RunPaths.relative(given)
  end

  def test_an_elf_file_that_cannot_be_read_is_an_error_naming_it
    error = assert_raises(Fledge::Error) { RunPaths.relative(entries("lib/broken.so" => "\x7FELF".b)) }

    assert_includes error.message, "lib/broken.so"
  end

  # NativeBuild reads what the runtime's Ruby built from disk, so the
  # files that reach the app are those it returns.
  def test_a_compiled_gem_ships_every_compiled_file_cleaned
    package = Fledge::GemPackage.new(FakeGem.build(@dir, "greet", "1.0.0", files: { "lib/greet.rb" => "", "ext/extconf.rb" => "" }, extensions: ["ext/extconf.rb"]).path)
    gem = Fledge::LockedGem.new(name: "greet", version: "1.0.0", platform: "ruby", remote: "https://rubygems.org/", sha256: "", credentials: nil)
    gem_dir = File.join(@dir, "work", "gems", "gems", "greet-1.0.0")
    extension_dir = File.join(@dir, "work", "gems", "extensions", "x86_64-linux", "4.1.0", "greet-1.0.0")
    [File.join(gem_dir, "lib/greet/greet.so"), File.join(extension_dir, "greet/greet.so")].each do |path|
      FileUtils.mkdir_p(File.dirname(path))
      File.binwrite(path, Binaries.elf(needed: ["libc.so.6"], runpath: "/opt/xml/lib:${ORIGIN}/../lib"))
    end

    compiled = compile(package, gem, gem_dir, extension_dir).fetch(gem)

    paths = compiled.entries("gems").select { |entry| entry.path.end_with?(".so") }
    assert_equal 2, paths.size
    assert_equal(["${ORIGIN}/../lib"], run_paths(paths).values.flatten.uniq)
  end

  # A NativeBuild whose runtime's Ruby has already built +package+ into
  # +gem_dir+ and +extension_dir+.
  def compile(package, gem, gem_dir, extension_dir)
    build = Fledge::NativeBuild.new(platform: LINUX, runtimes: nil, work: File.join(@dir, "work"), log: StringIO.new)
    ruby = Object.new
    ruby.define_singleton_method(:home) { File.join(File.dirname(File.dirname(gem_dir)), "") }
    ruby.define_singleton_method(:run) { |_jobs| [{ "gem_dir" => gem_dir, "extension_dir" => extension_dir }] }
    build.instance_variable_set(:@runtime_ruby, ruby)
    build.call({ gem => package }, build_args: {})
  end
end
