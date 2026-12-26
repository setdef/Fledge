# frozen_string_literal: true

require_relative "test_helper"
require "json"
require "open3"

# Fledge::MacBundle's Info.plist keys for the files and folders an app
# opens, and, on a Mac, what plutil reads of them.
class MacBundleTest < Minitest::Test
  ASSOCIATION = Fledge::Config::FileAssociation

  def identity(file_associations)
    Fledge::Identity.new(name: "Hello Window", kind: "windowed", identifier: "com.example.HelloWindow", version: "1.2.3", publisher: nil,
      copyright: nil, icon: nil, description: nil, long_description: nil, homepage: nil, file_associations:)
  end

  def info(file_associations, build: nil)
    Fledge::MacBundle.new(identity(file_associations).with(build:), folder: "dist").info
  end

  # CFBundleShortVersionString is what a person sees, the version's
  # numbers; CFBundleVersion is the build number the App Store and updaters
  # compare, the identity's, or else the same numbers.
  def test_the_build_number_is_the_identitys_or_else_the_versions
    assert_equal %w[1.2.417 1.2.3], info([], build: "1.2.417").values_at("CFBundleVersion", "CFBundleShortVersionString")
    assert_equal %w[1.2.3 1.2.3], info([]).values_at("CFBundleVersion", "CFBundleShortVersionString")
  end

  # Each entry is a document type ranked Alternate: offered, and never
  # the default unless the person makes it one. A folder is
  # public.folder; extensions and MIME types are as electron-builder
  # writes them, and content types are LSItemContentTypes.
  def test_declares_each_document_type_ranked_alternate
    types = info([
      ASSOCIATION.new(name: "Project folder", role: "viewer", extensions: [], mime_types: [], content_types: [], folders: true, defines_type: false),
      ASSOCIATION.new(name: "Project archive", role: "editor", extensions: ["zip"], mime_types: ["application/zip"], content_types: [],
        folders: false, defines_type: false),
      ASSOCIATION.new(name: "Picture", role: "viewer", extensions: [], mime_types: [], content_types: ["public.png"], folders: false, defines_type: false),
    ]).fetch("CFBundleDocumentTypes")

    folder = { "CFBundleTypeName" => "Project folder", "CFBundleTypeRole" => "Viewer", "LSHandlerRank" => "Alternate" }
    archive = { "CFBundleTypeName" => "Project archive", "CFBundleTypeRole" => "Editor", "LSHandlerRank" => "Alternate" }
    picture = { "CFBundleTypeName" => "Picture", "CFBundleTypeRole" => "Viewer", "LSHandlerRank" => "Alternate" }
    assert_equal [
      folder.merge("LSItemContentTypes" => ["public.folder"]),
      archive.merge("CFBundleTypeExtensions" => ["zip"], "CFBundleTypeMIMETypes" => ["application/zip"]),
      picture.merge("LSItemContentTypes" => ["public.png"]),
    ], types
    refute info([]).key?("CFBundleDocumentTypes"), "an app that opens nothing declares nothing"
  end

  # Launch Services tells a person with an older Mac that the app needs a
  # newer macOS, from this key.
  def test_the_bundle_of_an_app_that_needs_a_newer_macos_says_which
    mac = Fledge::Platform.find("arm64-darwin").needing_macos("27.0")

    bundle = Fledge::MacBundle.for(identity([]), platform: mac, folder: "dist")

    assert_equal "27.0", bundle.info.fetch("LSMinimumSystemVersion")
  end

  # installed.yml's check of a windowed app runs where there is no Ruby to
  # ask, so it names the macOS floor itself; it must be the one the
  # bundle writes, or a move of the floor turns that check red.
  def test_windowed_delivery_expects_the_floor_the_bundle_writes
    script = File.read(File.expand_path("../.github/scripts/deliver-windowed.sh", __dir__))
    expected = script[/^\s*expect LSMinimumSystemVersion .* (\S+)$/, 1]

    refute_nil expected, "deliver-windowed.sh no longer checks LSMinimumSystemVersion"
    assert_equal info([]).fetch("LSMinimumSystemVersion"), expected
  end

  # A signer that leaves a bundle as it is, so that the test needs no
  # codesign.
  Unsigned = Object.new
  def Unsigned.sign_bundle(*, **) = nil

  # The Info.plist that finishing a bundle of +identity+ writes into +dir+.
  def written(dir, identity)
    launcher = File.join(dir, "launcher")
    File.write(launcher, "")
    bundle = Fledge::MacBundle.new(identity, folder: dir)
    bundle.finish(launcher, signing: Unsigned)
    File.binread(File.join(bundle.path, "Contents", "Info.plist"))
  end

  # XML, written in Ruby, so that every computer writes the same bytes.
  def test_writes_the_keys_as_an_xml_property_list
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "Hello Window.app", "Contents", "Resources"))

      plist = written(dir, identity([]).with(name: "Hello Window", copyright: "\u00A9 <2026> & co"))

      assert plist.start_with?('<?xml version="1.0" encoding="UTF-8"?>'), plist
      assert_includes plist, "\t<key>NSHighResolutionCapable</key>\n\t<true/>\n"
      assert_includes plist.dup.force_encoding(Encoding::UTF_8), "<string>\u00A9 &lt;2026&gt; &amp; co</string>"
    end
  end

  # Apple's plutil reads them back.
  def test_plutil_reads_them_back
    skip "plutil is macOS's" unless RUBY_PLATFORM.include?("darwin")

    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "Hello Window.app", "Contents", "Resources"))
      folder = ASSOCIATION.new(name: "Project folder", role: "viewer", extensions: [], mime_types: [], content_types: [], folders: true, defines_type: false)
      written(dir, identity([folder]))
      plist = File.join(dir, "Hello Window.app", "Contents", "Info.plist")

      out, = Open3.capture2("plutil", "-extract", "CFBundleDocumentTypes.0.LSItemContentTypes.0", "raw", "-o", "-", plist)
      assert_equal "public.folder\n", out
      out, = Open3.capture2("plutil", "-extract", "CFBundleDocumentTypes.0.LSHandlerRank", "raw", "-o", "-", plist)
      assert_equal "Alternate\n", out
    end
  end
end
