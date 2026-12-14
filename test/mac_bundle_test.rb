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

  # installed.yml's check of a windowed app runs where there is no Ruby to
  # ask, so it names the macOS floor itself; it must be the one the
  # bundle writes, or a move of the floor turns that check red.
  def test_windowed_delivery_expects_the_floor_the_bundle_writes
    script = File.read(File.expand_path("../.github/scripts/deliver-windowed.sh", __dir__))
    expected = script[/^\s*expect LSMinimumSystemVersion .* (\S+)$/, 1]

    refute_nil expected, "deliver-windowed.sh no longer checks LSMinimumSystemVersion"
    assert_equal info([]).fetch("LSMinimumSystemVersion"), expected
  end

  # plutil, which writes the bundle's Info.plist, reads them back.
  def test_plutil_reads_them_back
    skip "plutil is macOS's" unless RUBY_PLATFORM.include?("darwin")

    Dir.mktmpdir do |dir|
      json = File.join(dir, "Info.plist.json")
      plist = File.join(dir, "Info.plist")
      folder = ASSOCIATION.new(name: "Project folder", role: "viewer", extensions: [], mime_types: [], content_types: [], folders: true, defines_type: false)
      File.write(json, JSON.generate(info([folder])))
      _, status = Open3.capture2e("plutil", "-convert", "xml1", "-o", plist, json)
      assert_predicate status, :success?
      out, = Open3.capture2("plutil", "-extract", "CFBundleDocumentTypes.0.LSItemContentTypes.0", "raw", "-o", "-", plist)
      assert_equal "public.folder\n", out
      out, = Open3.capture2("plutil", "-extract", "CFBundleDocumentTypes.0.LSHandlerRank", "raw", "-o", "-", plist)
      assert_equal "Alternate\n", out
    end
  end
end
