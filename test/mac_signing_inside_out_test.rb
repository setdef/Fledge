# frozen_string_literal: true

require_relative "test_helper"

# The order in which a Mac app's files of code are signed.
class MacSigningInsideOutTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  # What is signed first, in any order, and what after it, in this order.
  def sorted(*files)
    Fledge::MacSigning::InsideOut.sort(files.map { |path| File.join(@dir, path) }).map { |paths| paths.map { |path| path.delete_prefix("#{@dir}/") } }
  end

  def info(bundle, text)
    FileUtils.mkdir_p(File.join(@dir, bundle, "Contents"))
    File.write(File.join(@dir, bundle, "Contents/Info.plist"), text)
  end

  def test_an_inner_bundle_is_signed_before_the_one_around_it_and_after_the_code_in_it
    loose = %w[bin/ruby A.app/Contents/Resources/x.dylib A.app/Contents/PlugIns/B.appex/Contents/Resources/y.dylib]
    inner, outer = "A.app/Contents/PlugIns/B.appex/Contents/MacOS/B", "A.app/Contents/MacOS/A"

    assert_equal [loose, [inner, outer]], sorted(outer, *loose, inner)
  end

  def test_a_frameworks_library_is_signed_after_the_other_code_in_it
    framework = "A.app/Contents/Frameworks/F.framework/Versions/A"

    assert_equal [["#{framework}/Libraries/x.dylib", "#{framework}/F.dylib"], ["#{framework}/F", "A.app/Contents/MacOS/A"]],
      sorted("A.app/Contents/MacOS/A", "#{framework}/F", "#{framework}/Libraries/x.dylib", "#{framework}/F.dylib")
  end

  def test_a_bundles_own_program_is_signed_after_the_others_beside_it
    info("A.app", "<plist><dict><key>CFBundleExecutable</key><string>Main</string></dict></plist>")

    assert_equal [[], %w[A.app/Contents/MacOS/A A.app/Contents/MacOS/Z A.app/Contents/MacOS/Main]],
      sorted("A.app/Contents/MacOS/Main", "A.app/Contents/MacOS/A", "A.app/Contents/MacOS/Z")
  end

  # An iOS app's layout, and that of a framework with no versions: the program
  # is beside the list, or beside the folder that has it.
  def test_a_bundle_without_a_contents_folder_is_signed_after_the_code_in_it
    ["Info.plist", "Resources/Info.plist"].each do |list|
      FileUtils.mkdir_p(File.dirname(File.join(@dir, "A.app", list)))
      File.write(File.join(@dir, "A.app", list), "<plist><dict><key>CFBundleExecutable</key><string>Main</string></dict></plist>")

      assert_equal [%w[A.app/Frameworks/x.dylib bin/ruby], %w[A.app/z.dylib A.app/Main]],
        sorted("A.app/Main", "A.app/Frameworks/x.dylib", "A.app/z.dylib", "bin/ruby"), list
      FileUtils.rm_rf(File.join(@dir, "A.app"))
    end
  end

  # A file at the top of a Mac app is no program of the app's, whatever its name.
  def test_code_beside_an_apps_contents_folder_is_signed_first
    info("A.app", "<plist><dict/></plist>")

    assert_equal [["A.app/A"], ["A.app/Contents/MacOS/A"]], sorted("A.app/Contents/MacOS/A", "A.app/A")
  end

  def test_a_frameworks_library_is_its_program_when_no_list_says
    version = "F.framework/Versions/A"
    FileUtils.mkdir_p(File.join(@dir, version, "Resources"))
    File.write(File.join(@dir, version, "Resources/Info.plist"), "bplist00")

    assert_equal [[], ["#{version}/Z.dylib", "#{version}/F"]], sorted("#{version}/F", "#{version}/Z.dylib")
  end

  # Xcode writes the list in binary.
  def test_a_bundle_whose_list_does_not_say_has_a_program_of_its_own_name
    ["bplist00", "<plist><dict/></plist>"].each do |text|
      info("A.app", text)

      assert_equal [[], %w[A.app/Contents/MacOS/Z A.app/Contents/MacOS/A]], sorted("A.app/Contents/MacOS/A", "A.app/Contents/MacOS/Z"), text
    end
  end
end
