# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/app_with_fledge"

# What an app with Fledge in it says of the gems that were compiled for it
# (Fledge::VendoredGems::Manifest).
class VendoredGemsManifestTest < Minitest::Test
  include AppWithFledge

  PATH = "tools/fledge/gems/greet.json"

  def manifest(folder) = Fledge::VendoredGems::Manifest.read(File.read(File.join(folder, PATH)))

  def test_an_app_with_fledge_says_where_it_has_a_compiled_gem_and_from_what
    greet = source("greet")
    folder = engine(greet, FakeGem.build(@gems, "plain"))
    said = manifest(folder)

    assert_equal ["greet.json"], Dir.children(File.dirname(File.join(folder, PATH)))
    assert_equal ["greet", "1.0.0", "arm64-darwin", "sha256 #{greet.sha256}"], [said.origin.name, said.origin.version, said.origin.platform, said.origin.source]
    assert_equal ["#{GEM_DIR}/gems/greet-1.0.0", ["lib/greet/greet.bundle"]], [said.folder, said.built]
    assert_equal ["extensions/arm64-darwin-25/4.1.0+5/greet-1.0.0", %w[gem.build_complete greet greet/greet.bundle]], [said.extension_dir, said.extensions]
  end

  def test_an_app_without_fledge_has_none
    greet = source("greet")
    root = app("plain", greet)
    Vendored.keep_for_mac(root, @runtimes, [greet], content: MACHO)

    status, err = build_with({}, root)

    assert_equal 0, status, err
    refute_path_exists File.join(@dir, "dist", "Plain-arm64-darwin", "tools")
  end

  # What comes back is what a build that compiled the gem would have.
  def test_the_record_has_the_bytes_of_the_app
    folder = engine(source("greet"))
    record = manifest(folder).record(folder)

    assert_equal [["lib/greet/greet.bundle", 0o755, MACHO]], record.files("built").map { |entry| [entry.path, Gem.win_platform? ? 0o755 : entry.mode, entry.content] }
    assert_equal %w[gem.build_complete greet greet/greet.bundle], record.files("extensions").map(&:path)
    assert_equal ["extensions/arm64-darwin-25/4.1.0+5/greet-1.0.0"], record.files("extension folder").map(&:path)
  end

  def unusable = assert_raises(Fledge::VendoredGems::Record::Unusable) { yield }.message

  # Whoever can change the app can change what it says of its gems.
  def test_a_manifest_that_fledge_never_writes_is_refused
    text = File.read(File.join(engine(source("greet")), PATH))
    said = JSON.parse(text)
    forged = {
      "a path out of the app" => said.merge("built" => ["../../../../../../../secret"]),
      "a gem's folder out of the app" => said.merge("folder" => "../elsewhere"),
      "an absolute gem folder" => said.merge("gem_dir" => "/etc"),
      "an extensions folder out of the app" => said.merge("extension_dir" => "../../../../../.."),
      "a number for a path" => said.merge("extensions" => [1]),
      "no list" => said.merge("built" => "lib"),
      "no origin" => said.except("origin"),
      "a list of dependencies" => said.merge("origin" => said["origin"].merge("dependencies" => [[1, 2]])),
      "another shape" => [],
    }

    forged.each { |what, forgery| assert_equal("is damaged", unusable { Fledge::VendoredGems::Manifest.read(JSON.generate(forgery)) }, what) }
    assert_equal("is damaged", unusable { Fledge::VendoredGems::Manifest.read(text.chop.chop) })
    assert_equal("is damaged", unusable { Fledge::VendoredGems::Manifest.read(text.sub("lib/greet", "lib/\xFF")) })
  end

  def test_a_manifest_of_what_no_build_leaves_is_refused
    folder = engine(source("greet"))
    said = manifest(folder)

    assert_equal("is damaged", unusable { said.with(built: ["lib/greet"]).record(folder) }, "a folder among the gem's files")
    assert_equal("is damaged", unusable { said.with(origin: said.origin.with(platform: "ios")).record(folder) }, "a phone's gem")
    assert_equal("lacks lib/more.bundle, which a build left there", unusable { said.with(built: ["lib/more.bundle"]).record(folder) })
  end

  # A link in the app could lead to a person's file, which another app would
  # then have.
  def test_a_link_that_leads_out_of_the_app_is_refused
    folder = engine(source("greet"))
    secret = File.join(@dir, "secret")
    File.write(secret, "secret")
    file = File.join(folder, GEM_DIR, "gems/greet-1.0.0/lib/greet/greet.bundle")
    File.delete(file)
    begin
      File.symlink(secret, file)
    rescue NotImplementedError, SystemCallError
      skip "this account may not make a symbolic link"
    end

    assert_equal("has a link out of the app, lib/greet/greet.bundle", unusable { manifest(folder).record(folder) })
  end
end
