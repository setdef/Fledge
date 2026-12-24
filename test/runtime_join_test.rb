# frozen_string_literal: true

require "digest"
require "json"
require_relative "test_helper"
require "fledge/runtime_join"

# Fledge::RuntimeJoin, which makes a runtime of an archive of Outfit's
# ruby and the kit of what Fledge adds to it. The archives here are
# shaped as those two are, and say modes and links that a disk or a umask
# would not keep, so that only their headers can.
class RuntimeJoinTest < Minitest::Test
  LINUX = Fledge::Platform.find("x86_64-linux")
  WINDOWS = Fledge::Platform.find("x64-mingw-ucrt")

  OUTFIT = {
    "bin" => :directory,
    "bin/ruby" => "Outfit's ruby\n",
    "lib" => :directory,
    "lib/libruby.so.4.1" => "libruby\n",
    "lib/libruby.so" => { link: "libruby.so.4.1" },
    "libexec" => :directory,
    "libexec/shared" => { bytes: "shared\n", mode: 0o666 },
    "notices" => :directory,
    "notices/NOTICES.txt" => "Outfit's notices\n",
    "notices/sources" => :directory,
    "notices/sources/glibc" => :directory,
    "notices/sources/glibc/BUILD.txt" => "how\n",
    "RUBY_DESCRIPTION" => "ruby 4.1.0dev\n",
  }.freeze

  ADDED = {
    "launcher" => { bytes: "launcher\n", mode: 0o777 },
    "bin" => :directory,
    "bin/ruby" => { bytes: "Fledge's ruby\n", mode: 0o755 },
    "notices" => :directory,
    "notices/NOTICES.txt" => "Fledge's notices\n",
  }.freeze

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # Packs +files+ as an archive with one top folder +top+, saying each
  # mode and link in its headers.
  def archive(name, top, files)
    folder = File.join(@dir, "#{name}-files", top)
    known = files.to_h { |path, file| [path, entry(path, file)] }
    known.each_value do |each|
      target = File.join(folder, each.path)
      FileUtils.mkdir_p((each.type == :directory) ? target : File.dirname(target))
      File.binwrite(target, each.content) if each.type == :file
    end
    Fledge::Archive.pack(folder, to: File.join(@dir, name), known:)
  end

  def entry(path, file)
    case file
    when :directory then Fledge::Entry.directory(path)
    when String then Fledge::Entry.file(path, file)
    else
      file[:link] ? Fledge::Entry.symlink(path, file[:link]) : Fledge::Entry.file(path, file.fetch(:bytes), mode: file.fetch(:mode))
    end
  end

  def outfit(files = OUTFIT)
    archive("ruby.tar.gz", "ruby-x86_64_linux", files)
  end

  def kit(files = ADDED, ruby:, top: "x86_64-linux", sha256: Digest::SHA256.file(ruby).hexdigest)
    pair = { "outfit" => { "url" => "https://example.invalid/ruby.tar.gz", "sha256" => sha256 } }
    archive("kit.tar.gz", top, files.merge(Fledge::RuntimeJoin::MANIFEST => JSON.generate(pair)))
  end

  def joined(platform = LINUX, added: ADDED, files: OUTFIT)
    ruby = outfit(files)
    Fledge::RuntimeJoin.new(platform).call(kit: kit(added, ruby:), outfit: ruby, to: File.join(@dir, "out", "runtime.tar.gz"))
  end

  def headers(path)
    Fledge::Archive::Headers.read(path).to_h { |each| [each.path, [each.type, each.mode, each.link]] }
  end

  def test_the_runtime_holds_outfits_files_and_the_kits_under_the_kits_top_folder
    runtime = joined

    assert_equal %w[
      x86_64-linux
      x86_64-linux/RUBY_DESCRIPTION
      x86_64-linux/bin
      x86_64-linux/bin/ruby
      x86_64-linux/launcher
      x86_64-linux/lib
      x86_64-linux/lib/libruby.so
      x86_64-linux/lib/libruby.so.4.1
      x86_64-linux/libexec
      x86_64-linux/libexec/shared
      x86_64-linux/notices
      x86_64-linux/notices/NOTICES.txt
      x86_64-linux/notices/outfit
      x86_64-linux/notices/outfit/NOTICES.txt
      x86_64-linux/notices/outfit/sources
      x86_64-linux/notices/outfit/sources/glibc
      x86_64-linux/notices/outfit/sources/glibc/BUILD.txt
    ], headers(runtime).keys.sort
    assert_equal "Fledge's ruby\n", Fledge::Archive.read(runtime, "x86_64-linux/bin/ruby")
    assert_equal "Fledge's notices\n", Fledge::Archive.read(runtime, "x86_64-linux/notices/NOTICES.txt")
    assert_equal "Outfit's notices\n", Fledge::Archive.read(runtime, "x86_64-linux/notices/outfit/NOTICES.txt")
  end

  def under_umask(mask)
    before = File.umask(mask)
    yield
  ensure
    File.umask(before)
  end

  # Under a umask that keeps a file to its owner, as tar unpacks it: the
  # headers say each mode, but for leave to write by anyone else, which
  # Outfit's Windows ruby gives and no app should.
  def test_modes_and_links_are_what_both_archives_headers_say_less_others_leave_to_write
    ruby = outfit
    pinned = kit(ruby:)

    found = headers(under_umask(0o077) { Fledge::RuntimeJoin.new(LINUX).call(kit: pinned, outfit: ruby, to: File.join(@dir, "out", "runtime.tar.gz")) })

    assert_equal [:file, 0o644, ""], found.fetch("x86_64-linux/libexec/shared")
    assert_equal [:file, 0o755, ""], found.fetch("x86_64-linux/launcher")
    assert_equal [:file, 0o755, ""], found.fetch("x86_64-linux/bin/ruby")
    assert_equal [:directory, 0o755, ""], found.fetch("x86_64-linux/libexec")
    assert_equal [:symlink, 0o777, "libruby.so.4.1"], found.fetch("x86_64-linux/lib/libruby.so")
  end

  # What lets a runtime joined on one system stand for the one CI tested on
  # another: every file, folder, and link of the two parts, with the mode,
  # the link's target, and the bytes that the parts give, whatever the disk
  # of the computer that joins them keeps.
  def test_every_system_joins_the_same_files_modes_links_and_bytes
    runtime = joined

    found = headers(runtime).map do |path, (type, mode, link)|
      [path, type, format("%o", mode), (type == :file) ? Fledge::Archive.read(runtime, path) : link]
    end

    assert_equal [
      ["x86_64-linux", :directory, "755", ""],
      ["x86_64-linux/RUBY_DESCRIPTION", :file, "644", "ruby 4.1.0dev\n"],
      ["x86_64-linux/bin", :directory, "755", ""],
      ["x86_64-linux/bin/ruby", :file, "755", "Fledge's ruby\n"],
      ["x86_64-linux/launcher", :file, "755", "launcher\n"],
      ["x86_64-linux/lib", :directory, "755", ""],
      ["x86_64-linux/lib/libruby.so", :symlink, "777", "libruby.so.4.1"],
      ["x86_64-linux/lib/libruby.so.4.1", :file, "644", "libruby\n"],
      ["x86_64-linux/libexec", :directory, "755", ""],
      ["x86_64-linux/libexec/shared", :file, "644", "shared\n"],
      ["x86_64-linux/notices", :directory, "755", ""],
      ["x86_64-linux/notices/NOTICES.txt", :file, "644", "Fledge's notices\n"],
      ["x86_64-linux/notices/outfit", :directory, "755", ""],
      ["x86_64-linux/notices/outfit/NOTICES.txt", :file, "644", "Outfit's notices\n"],
      ["x86_64-linux/notices/outfit/sources", :directory, "755", ""],
      ["x86_64-linux/notices/outfit/sources/glibc", :directory, "755", ""],
      ["x86_64-linux/notices/outfit/sources/glibc/BUILD.txt", :file, "644", "how\n"],
    ], found.sort_by(&:first)
  end

  def test_a_windows_runtime_holds_outfits_ruby_in_its_ruby_folder
    added = { "launcher.exe" => "launcher\n", "ruby" => :directory, "ruby/bin" => :directory, "ruby/bin/ruby" => "Fledge's\n" }

    runtime = joined(WINDOWS, added:, files: OUTFIT.reject { |_path, file| file.is_a?(Hash) })

    assert_equal %w[
      x86_64-linux
      x86_64-linux/RUBY_DESCRIPTION
      x86_64-linux/launcher.exe
      x86_64-linux/notices
      x86_64-linux/notices/outfit
      x86_64-linux/notices/outfit/NOTICES.txt
      x86_64-linux/notices/outfit/sources
      x86_64-linux/notices/outfit/sources/glibc
      x86_64-linux/notices/outfit/sources/glibc/BUILD.txt
      x86_64-linux/ruby
      x86_64-linux/ruby/bin
      x86_64-linux/ruby/bin/ruby
      x86_64-linux/ruby/lib
      x86_64-linux/ruby/lib/libruby.so.4.1
      x86_64-linux/ruby/libexec
    ], headers(runtime).keys.sort
    assert_equal "Fledge's\n", Fledge::Archive.read(runtime, "x86_64-linux/ruby/bin/ruby")
  end

  def test_the_path_of_each_of_outfits_files_in_a_runtime
    paths = ["notices", "notices/sbom.spdx.json", "noticeset", "lib/notices", "RUBY_DESCRIPTION", "bin/ruby"]

    assert_equal ["notices/outfit", "notices/outfit/sbom.spdx.json", "ruby/noticeset", "ruby/lib/notices", "RUBY_DESCRIPTION", "ruby/bin/ruby"],
      paths.map { |path| Fledge::RuntimeJoin.path(path, folder: "ruby/") }
    assert_equal "noticeset", Fledge::RuntimeJoin.path("noticeset", folder: "")
  end

  def test_unpack_lays_outfits_ruby_out_as_a_runtime_holds_it
    into = File.join(@dir, "stage")

    Fledge::RuntimeJoin.new(WINDOWS).unpack(outfit(OUTFIT.reject { |_path, file| file.is_a?(Hash) }), into:)

    assert_path_exists File.join(into, "ruby", "bin", "ruby")
    assert_path_exists File.join(into, "notices", "outfit", "sources", "glibc", "BUILD.txt")
    assert_path_exists File.join(into, "RUBY_DESCRIPTION")
    refute_path_exists File.join(into, "ruby", "notices")
    assert_equal ["stage"], Dir.children(@dir).grep_v(/files|tar\.gz/), "nothing is left beside the runtime"
  end

  def test_a_ruby_without_notices_is_joined_as_it_is
    runtime = joined(files: OUTFIT.reject { |path, _file| path.start_with?("notices") })

    assert_equal ["x86_64-linux/notices", "x86_64-linux/notices/NOTICES.txt"], headers(runtime).keys.grep(/notices/).sort
  end

  def test_an_archive_without_a_manifest_is_no_kit
    ruby = outfit
    other = archive("kit.tar.gz", "x86_64-linux", ADDED)

    error = assert_raises(Fledge::Error) { Fledge::RuntimeJoin.new(LINUX).call(kit: other, outfit: ruby, to: File.join(@dir, "out", "runtime.tar.gz")) }

    assert_equal "#{other} is no kit: it holds no fledge-kit.json", error.message
  end

  # The folder Fledge::Archive.unpack is given in each call, as its parent
  # and its name, while the block runs.
  def unpacked_into
    unpack = Fledge::Archive.method(:unpack)
    seen = []
    Fledge::Archive.singleton_class.__send__(:remove_method, :unpack)
    Fledge::Archive.define_singleton_method(:unpack) do |archive, into:, only: []|
      seen << [File.dirname(into), File.basename(into)]
      unpack.call(archive, into:, only:)
    end
    yield
    seen
  ensure
    Fledge::Archive.singleton_class.__send__(:remove_method, :unpack)
    Fledge::Archive.define_singleton_method(:unpack, unpack)
  end

  # The join works in the computer's temporary folder, and lays Outfit's
  # ruby out inside it.
  def test_each_folder_a_join_works_in_says_what_it_is
    ruby = outfit
    pinned = kit(ruby:)

    seen = unpacked_into { Fledge::RuntimeJoin.new(LINUX).call(kit: pinned, outfit: ruby, to: File.join(@dir, "out", "runtime.tar.gz")) }

    (ruby_in, ruby_work), (kit_in, join_work) = seen
    assert_equal [File.join(kit_in, join_work), Fledge::LongPath.of(Dir.tmpdir)], [ruby_in, kit_in]
    assert [ruby_work, join_work].all? { |name| name.start_with?(".fledge-join-") }, "#{ruby_work} #{join_work}"
  end

  def test_another_ruby_than_the_kits_is_refused_before_anything_is_written
    ruby = outfit
    pinned = kit(ruby:, sha256: "0" * 64)
    to = File.join(@dir, "out", "runtime.tar.gz")

    error = assert_raises(Fledge::Error) { Fledge::RuntimeJoin.new(LINUX).call(kit: pinned, outfit: ruby, to:) }

    assert_equal "#{ruby} has SHA-256 #{Digest::SHA256.file(ruby).hexdigest}, but #{pinned} was tested with " \
      "https://example.invalid/ruby.tar.gz, whose SHA-256 is #{'0' * 64}.", error.message
    refute_path_exists File.dirname(to)
  end

  # The archive is written beside the runtime before it takes its place,
  # and a join that can't put it there takes it away.
  def test_a_join_that_cannot_put_the_runtime_in_place_leaves_nothing_beside_it
    ruby = outfit
    pinned = kit(ruby:)
    to = File.join(@dir, "out", "runtime.tar.gz")
    FileUtils.mkdir_p(File.join(to, "in-the-way"))

    assert_raises(SystemCallError) { Fledge::RuntimeJoin.new(LINUX).call(kit: pinned, outfit: ruby, to:) }

    assert_equal ["runtime.tar.gz"], Dir.children(File.dirname(to))
  end

  def test_a_join_that_fails_leaves_the_runtime_that_was_there
    to = File.join(@dir, "out", "runtime.tar.gz")
    FileUtils.mkdir_p(File.dirname(to))
    File.write(to, "before")
    ruby = File.join(@dir, "ruby.tar.gz")
    File.write(ruby, "no archive")

    assert_raises(Fledge::Error) { Fledge::RuntimeJoin.new(LINUX).call(kit: kit(ruby:), outfit: ruby, to:) }

    assert_equal "before", File.read(to)
    assert_equal ["runtime.tar.gz"], Dir.children(File.dirname(to))
  end
end
