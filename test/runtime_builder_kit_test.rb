# frozen_string_literal: true

require "digest"
require "json"
require_relative "test_helper"
require_relative "../tasks/runtime_builder"

# RuntimeBuilder::Kit, which writes the kit of a runtime from the folder
# a recipe built on Outfit's ruby.
class RuntimeBuilderKitTest < Minitest::Test
  PIN = { "url" => "https://example.invalid/ruby.tar.gz", "sha256" => "ab" * 32, "sbom" => { "url" => "no part of the pair" } }.freeze

  OUTFIT = {
    "bin/ruby" => "Outfit's ruby\n",
    "lib/libruby.so.1" => "libruby\n",
    "lib/libruby.so.2" => "another\n",
    "lib/set.rb" => "class Set; end\n",
    "notices/NOTICES.txt" => "notices\n",
  }.freeze

  # Fledge's RubyGems defaults, which every recipe adds, in the folder of
  # the ruby's standard library.
  DEFAULTS = "lib/ruby/4.1.0/rubygems/defaults/operating_system.rb"

  def setup
    @dir = Dir.mktmpdir
    @join = Fledge::RuntimeJoin.new(Fledge::Platform.find("x86_64-linux"))
    ruby = File.join(@dir, "files", "ruby-x86_64_linux")
    OUTFIT.each { |path, text| write(ruby, path, text) }
    File.symlink("libruby.so.1", File.join(ruby, "lib/libruby.so"))
    File.symlink("libruby.so.1", File.join(ruby, "lib/libruby.dylib"))
    @outfit = Fledge::Archive.pack(ruby, to: File.join(@dir, "ruby.tar.gz"))
    @stage = File.join(@dir, "stage", "x86_64-linux")
    @join.unpack(@outfit, into: @stage)
    write(@stage, DEFAULTS, "defaults\n")
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def write(folder, path, text, mode: 0o644)
    file = File.join(folder, path)
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, text)
    File.chmod(mode, file)
  end

  def kit(**)
    RuntimeBuilder::Kit.new(@join).write(@stage, outfit: @outfit, pin: PIN, to: File.join(@dir, "out", "kit.tar.gz"), **)
  end

  def relink(path, target)
    File.delete(File.join(@stage, path))
    File.symlink(target, File.join(@stage, path))
  end

  def test_the_kit_holds_what_the_folder_adds_to_outfits_ruby_or_changes_in_it
    write(@stage, "launcher", "launcher\n", mode: 0o755)
    write(@stage, "bin/ruby", "Fledge's ruby\n", mode: 0o755)
    write(@stage, "tools/nsis/.keep", "")
    FileUtils.mkdir_p(File.join(@stage, "empty"))
    File.symlink("launcher", File.join(@stage, "added-link"))
    relink("lib/libruby.so", "libruby.so.2")
    File.delete(File.join(@stage, "lib/libruby.dylib"))
    write(@stage, "lib/libruby.dylib", "libruby\n")

    found = Fledge::Archive::Headers.read(kit).to_h { |entry| [entry.path, [entry.type, entry.link]] }

    assert_equal %w[
      x86_64-linux
      x86_64-linux/added-link
      x86_64-linux/bin
      x86_64-linux/bin/ruby
      x86_64-linux/empty
      x86_64-linux/fledge-kit.json
      x86_64-linux/launcher
      x86_64-linux/lib
      x86_64-linux/lib/libruby.dylib
      x86_64-linux/lib/libruby.so
      x86_64-linux/lib/ruby
      x86_64-linux/lib/ruby/4.1.0
      x86_64-linux/lib/ruby/4.1.0/rubygems
      x86_64-linux/lib/ruby/4.1.0/rubygems/defaults
      x86_64-linux/lib/ruby/4.1.0/rubygems/defaults/operating_system.rb
      x86_64-linux/tools
      x86_64-linux/tools/nsis
      x86_64-linux/tools/nsis/.keep
    ], found.keys.sort
    assert_equal [:symlink, "libruby.so.2"], found.fetch("x86_64-linux/lib/libruby.so")
    assert_equal [:symlink, "launcher"], found.fetch("x86_64-linux/added-link")
    assert_equal [:file, ""], found.fetch("x86_64-linux/lib/libruby.dylib")
  end

  def test_a_kit_says_which_archive_of_outfits_it_was_built_on_and_what_fits_it
    loads = { "SPDXRef-File-1" => "lib/libruby.so.1" }

    assert_equal({ "outfit" => { "url" => PIN.fetch("url"), "sha256" => PIN.fetch("sha256") }, "fit" => { "library" => "4.1.0", "loads" => loads } },
      JSON.parse(Fledge::Archive.read(kit(loads:), "x86_64-linux/fledge-kit.json")))
  end

  # Without them, no join could tell where they go in another ruby.
  def test_a_folder_without_rubygems_defaults_in_one_library_is_refused
    File.delete(File.join(@stage, DEFAULTS))

    assert_equal "the kit holds RubyGems defaults for no one Ruby library: ", assert_raises(RuntimeError) { kit }.message
  end

  # A folder of kits gets the archive each kit says it was tested with,
  # here from a download cache that has it, under Outfit's name.
  def test_a_folder_of_kits_gets_the_archives_they_were_tested_with
    folder = File.join(@dir, "folder")
    downloads = File.join(@dir, "downloads")
    sha256 = Digest::SHA256.file(@outfit).hexdigest
    pin = { "url" => "https://example.invalid/releases/download/v1/ruby.tar.gz", "sha256" => sha256 }
    FileUtils.mkdir_p([folder, File.join(downloads, sha256)])
    FileUtils.cp(@outfit, File.join(downloads, sha256, "ruby.tar.gz"))
    RuntimeBuilder::Kit.new(@join).write(@stage, outfit: @outfit, pin:, to: File.join(folder, "fledge-kit-1.2.3-x86_64-linux.tar.gz"))
    File.write(File.join(folder, "ruby.tar.gz"), "another release's")

    RuntimeBuilder.keep_outfits(folder, downloads:)

    assert_equal sha256, Digest::SHA256.file(File.join(folder, "ruby.tar.gz")).hexdigest
  end

  def test_a_folder_that_lacks_a_file_of_outfits_is_refused
    File.delete(File.join(@stage, "lib/set.rb"))

    error = assert_raises(RuntimeError) { kit }

    assert_equal "the runtime lacks lib/set.rb of Outfit's ruby, which a kit can't say", error.message
    refute_path_exists File.join(@dir, "out")
  end
end
