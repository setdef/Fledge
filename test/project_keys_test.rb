# frozen_string_literal: true

require_relative "test_helper"

# Fledge::MacBundle::ProjectKeys: the keys a project's property list adds to
# its windowed Mac app's Info.plist.
class ProjectKeysTest < Minitest::Test
  WINDOWED = "kind \"windowed\"\nidentifier \"com.example.CoolApp\"\n"

  # A value of each type a property list holds.
  VALUES = {
    "LSUIElement" => true,
    "NSMicrophoneUsageDescription" => "Records a note <now> & \"later\"",
    "Count" => 3,
    "Ratio" => 1.5,
    "Since" => DateTime.new(2026, 1, 2, 3, 4, 5),
    "Blob" => StringIO.new("\x00\xFF".b),
    "CFBundleURLTypes" => [{ "CFBundleURLSchemes" => ["coolapp"], "Empty" => {}, "None" => [] }],
  }.freeze

  def setup
    @dir = File.realpath(Dir.mktmpdir)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # The app of a project whose Info.plist holds +list+ (the text of the file,
  # when a String).
  def app(list, kdl: WINDOWED, path: nil)
    File.write(File.join(@dir, "main.rb"), "puts 1\n")
    File.write(File.join(@dir, "other.rb"), "puts 2\n")
    File.write(File.join(@dir, "fledge.kdl"), "name \"Cool App\"\n#{kdl}macos { info-plist \"Info.plist\" }\n")
    File.write(File.join(@dir, "Info.plist"), list.is_a?(String) ? list : Fledge::PropertyList.dump(list))
    Fledge::App.at(path ? File.join(@dir, path) : @dir)
  end

  def keys(...)
    Fledge::MacBundle::ProjectKeys.of(app(...))
  end

  def refusal(...)
    assert_raises(Fledge::Error) { keys(...) }.message
  end

  # Every type keeps its value through the file a developer writes and the
  # Info.plist the build writes.
  def test_every_value_a_property_list_holds_reaches_the_bundles_info_plist
    info = Fledge::MacBundle.new(app(VALUES).identity, folder: "dist", project_keys: keys(VALUES)).info
    written = Fledge::PropertyList.read(Fledge::PropertyList.dump(info))

    assert_equal plain(VALUES), plain(written.slice(*VALUES.keys))
    assert_equal "Cool App", written["CFBundleName"]
  end

  private def plain(value)
    case value
    when StringIO then value.string.b
    when Hash then value.transform_values { |each| plain(each) }
    when Array then value.map { |each| plain(each) }
    else value
    end
  end

  def test_the_development_region_and_the_high_resolution_key_take_the_projects_value
    theirs = { "CFBundleDevelopmentRegion" => "fr", "NSHighResolutionCapable" => false }
    info = Fledge::MacBundle.new(app(theirs).identity, folder: "dist", project_keys: keys(theirs)).info

    assert_equal theirs, info.slice(*theirs.keys)
  end

  def test_a_key_that_fledge_writes_from_a_setting_is_refused_with_the_setting
    Fledge::MacBundle::ProjectKeys::SETTINGS.each do |key, setting|
      assert_equal "Info.plist has #{key}, which Fledge writes from fledge.kdl's #{setting}. Take the key out of Info.plist, and use that setting.",
        refusal({ key => "x" }), key
    end
  end

  def test_a_key_that_fledge_writes_with_no_setting_is_refused
    said = refusal({ "CFBundlePackageType" => "APPL", "CFBundleInfoDictionaryVersion" => "6.0", "LSUIElement" => true })

    assert_equal "Info.plist has CFBundlePackageType, which Fledge writes. Take the key out of Info.plist.\n" \
      "Info.plist has CFBundleInfoDictionaryVersion, which Fledge writes. Take the key out of Info.plist.", said.lines.map(&:chomp).sort.reverse.join("\n")
  end

  # A key that Fledge starts writing has to be one of these.
  def test_every_key_that_fledge_writes_is_refused_or_takes_the_projects_value
    association = Fledge::Config::FileAssociation.new(name: "Note", role: "viewer", extensions: ["note"], mime_types: [], content_types: [],
      folders: false, defines_type: false)
    identity = app({}).identity.with(icon: Fledge::Icon.new(base: "art/icon", name: "icon"), copyright: "me", file_associations: [association])
    written = Fledge::MacBundle.new(identity, folder: "dist").info.keys

    known = Fledge::MacBundle::ProjectKeys
    assert_empty written - known::SETTINGS.keys - known::FIXED - known::REPLACEABLE
  end

  def test_a_file_that_is_missing_or_unreadable_stops_the_build
    assert_equal "fledge.kdl's info-plist takes a property list in XML, as Xcode writes one, and fledge can't read Info.plist: " \
      "it has no dictionary at its top. On a Mac, plutil -lint checks one, and plutil -convert xml1 turns a binary one into XML.", refusal("no list")

    made = app({})
    FileUtils.rm(File.join(@dir, "Info.plist"))
    assert_equal "fledge.kdl: macos: info-plist names Info.plist, and the project has no such file. Make it, or correct the path.",
      assert_raises(Fledge::Error) { Fledge::MacBundle::ProjectKeys.of(made) }.message
  end

  def test_a_project_with_no_windowed_program_is_refused
    message = "fledge.kdl: macos: info-plist is for a windowed app, whose bundle has an Info.plist, and a console app has none. " \
      "Take it out, or make the app windowed."

    assert_equal message, refusal({}, kdl: "kind \"console\"\n")
    assert_equal message, refusal({}, kdl: "program \"main.rb\" name=\"one\"\nprogram \"other.rb\" name=\"two\"\n")
  end

  def test_a_console_program_built_alone_from_a_project_with_a_windowed_one_ignores_the_file
    listed = "program \"main.rb\" name=\"one\" kind=\"windowed\" identifier=\"com.example.One\"\nprogram \"other.rb\" name=\"two\"\n"

    assert_empty keys("not a list", kdl: listed, path: "other.rb")
    assert_equal({ "A" => "b" }, keys({ "A" => "b" }, kdl: listed, path: "main.rb"))
  end

  def test_a_project_with_no_file_adds_nothing
    File.write(File.join(@dir, "main.rb"), "puts 1\n")

    assert_empty Fledge::MacBundle::ProjectKeys.of(Fledge::App.at(@dir))
  end
end
