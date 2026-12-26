# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"
require_relative "support/gems"
require "fledge/mobile_extensions"
require "fledge/native_build"

# What Cargo builds in a gem's folder for the computer that builds, which no
# app gets (Fledge::NativeBuild::CargoHost), in the folders that Cargo writes
# up to 1.99 and from 1.100. A gem's real package, and its folder as a build
# left it, written here. test/integration/cargo_host_test.rb runs Cargo.
class NativeBuildCargoHostTest < Minitest::Test
  FILES = { "lib/shout.rb" => "require 'shout/shout'\n", "ext/shout/extconf.rb" => "" }.freeze

  # A procedural macro's library, by the symbol that rustc finds its macros by.
  MACRO = "#{Binaries.elf}\0__rustc_proc_macro_decls_22a234b695c42b87__\0".b.freeze

  # What Cargo builds for the computer that builds, and beside it a library
  # that a build script made, in ext/shout/target/release.
  HOST = {
    "build/shout-fb41c786dea5ec4a/build-script-build" => "a program",
    "build/shout-fb41c786dea5ec4a/build_script_build-fb41c786dea5ec4a" => "a program",
    "deps/libmacros-4c282b3ae3a4d9f8.so" => MACRO,
    "build/macros/1992c2d2b85d8382/out/libmacros-1992c2d2b85d8382.so" => MACRO,
    "build/shout/407e1bea5b80e3fa/out/build_script_build" => "a program",
    "libmacros.so" => MACRO,
  }.freeze
  SCRIPTS = { "build/zlib/a1779bea32618f4f/out/libz.so" => "a library", "deps/libsyn-1992c2d2b85d8382.rlib" => "a crate" }.freeze

  # What Cargo builds for the app, in a release folder.
  APPS = { "libshout.so" => "the library", "deps/libshout.so" => "the library", "build/zlib/09277927c036f429/out/libz.so" => "a library" }.freeze

  TARGET = "ext/shout/target"

  def setup
    @dir = Dir.mktmpdir
    @package = Fledge::GemPackage.new(FakeGem.build(@dir, "shout", "1.0.0", files: FILES, extensions: ["ext/shout/extconf.rb"]).path)
    @gem_dir = File.join(@dir, "gems", "shout-1.0.0")
    write("", FILES)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def write(folder, files)
    files.each do |path, content|
      file = File.join(@gem_dir, folder, path)
      FileUtils.mkdir_p(File.dirname(file))
      File.binwrite(file, content)
    end
  end

  # Cargo's target folder, with what it notes of rustc, and its tag there and
  # in the folder of the target it builds for.
  def cargo(host: {}, target: {}, notes: { ".rustc_info.json" => "{}" })
    tag = { "CACHEDIR.TAG" => "#{Fledge::CacheTag::SIGNATURE}\n# This file is a cache directory tag created by cargo.\n" }
    write(TARGET, tag.merge(notes))
    write("#{TARGET}/release", host)
    write("#{TARGET}/x86_64-unknown-linux-musl", tag) unless target.empty?
    write("#{TARGET}/x86_64-unknown-linux-musl/release", target)
  end

  def under(folder, files)
    files.keys.map { |path| "#{TARGET}/#{folder}/#{path}" }
  end

  def built(**)
    Fledge::NativeBuild::BuiltFiles.of(@package, @gem_dir, **).map(&:path)
  end

  def test_an_app_for_another_platform_has_only_what_cargo_built_for_it
    cargo(host: HOST.merge(SCRIPTS), target: APPS)

    assert_equal under("x86_64-unknown-linux-musl/release", APPS).sort, built(cross: true).sort
  end

  # Whichever of its two marks Cargo's folder lacks: Cargo tags only a folder
  # that it makes, and writes no notes when CARGO_CACHE_RUSTC_INFO is 0.
  def test_cargos_folder_is_known_by_its_tag_or_by_its_notes
    cargo(host: SCRIPTS, target: APPS, notes: {})
    tagged = built(cross: true)
    write(TARGET, ".rustc_info.json" => "{}")
    File.delete(File.join(@gem_dir, TARGET, "CACHEDIR.TAG"))

    assert_equal under("x86_64-unknown-linux-musl/release", APPS).sort, tagged.sort
    assert_empty built(cross: true) & under("release", SCRIPTS)
  end

  # The path that a gem's Ruby loads on a desktop, where its Rakefile may copy
  # what Cargo built for the target.
  def test_a_library_that_the_gems_build_copied_beside_the_macros_ships
    cargo(host: HOST.merge("libshout.so" => "the library"), target: APPS)

    assert_equal ["#{TARGET}/release/libshout.so"], built(cross: true).grep(%r{\A#{TARGET}/release/})
  end

  # Cargo builds for the app and for itself in one folder there.
  def test_an_app_for_this_computer_has_all_but_macros_and_build_scripts
    cargo(host: HOST.merge(APPS, SCRIPTS))

    assert_equal under("release", APPS.merge(SCRIPTS)).grep(/\.so\z/).sort, built.sort
    assert_empty built(whole: true) & under("release", HOST)
    assert_empty under("release", APPS.merge(SCRIPTS)) - built(whole: true)
  end

  # A folder that another tool wrote has whatever names its author chose.
  def test_a_folder_that_cargo_did_not_write_ships_as_it_is
    files = { "release/build/libgreet.so" => "a library", "release/deps/table.txt" => "data", "build/x/build-script-build" => "data" }
    write("ext/shout/out", files)

    assert_equal files.keys.map { |path| "ext/shout/out/#{path}" }.sort, built(cross: true).sort
  end

  # A broken link, or one to a folder, has no bytes to look for a macro in.
  def test_a_link_with_a_librarys_name_ships
    File.symlink("nowhere", File.join(@gem_dir, "lib/libshout.so"))

    assert_equal ["lib/libshout.so"], built(cross: true)
  end

  # A gem that a project keeps compiled, by a Fledge that shipped them.
  def test_the_files_of_a_kept_gem_ship_without_them
    kept = { ".rustc_info.json" => "{}", **HOST.transform_keys { |path| "release/#{path}" }, "release/libshout.so" => "the library" }
      .map { |path, content| Fledge::Entry.file("#{TARGET}/#{path}", content) }

    assert_equal ["#{TARGET}/.rustc_info.json", "#{TARGET}/release/libshout.so"], Fledge::NativeBuild::BuiltFiles.shipping(kept).map(&:path)
  end

  # On Windows, a phone's build leaves a DLL, which is no code of a phone's.
  def test_a_phones_app_has_none_of_them_from_any_computer
    dll = "MZ\0__rustc_proc_macro_decls_22a234b695c42b87__\0".b
    cargo(host: { "deps/macros-4c282b3ae3a4d9f8.dll" => dll, "build/x/out/helper.dll" => "a DLL" }, target: { "deps/libshout.so" => Binaries.elf })

    assert_empty Fledge::MobileExtensions::LeftFiles.of(@package, @gem_dir)
  end
end
