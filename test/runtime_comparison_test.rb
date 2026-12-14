# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/runtime_comparison"
require "tmpdir"

# Whether a platform's default and opt-in runtimes hold the same files
# (ci.yml runs the tests and the parity check on the opt-in runtime only
# when they don't).
class RuntimeComparisonTest < Minitest::Test
  PLIST = <<~XML
    <plist version="1.0">
    <dict>
    	<key>AvailableLibraries</key>
    	<array>
    		<dict>
    			<key>LibraryIdentifier</key>
    			<string>%s</string>
    		</dict>
    		<dict>
    			<key>LibraryIdentifier</key>
    			<string>%s</string>
    		</dict>
    	</array>
    	<key>CFBundlePackageType</key>
    	<string>XFWK</string>
    </dict>
    </plist>
  XML

  FILES = { "bin/ruby" => "ruby", "lib/libruby.dylib" => "lib", "notices/sbom.spdx.json" => "default's" }.freeze

  # Writes a runtime of +files+ (paths to contents) as the archive +name+
  # in +dir+, with the files named in +runnable+ marked so, and a link
  # from lib/current to lib/libruby.dylib unless +link+ says otherwise.
  def archive(dir, name, files, runnable: %w[bin/ruby], link: "libruby.dylib")
    top = File.join(dir, "#{name}-tree", "fledge-runtime-x")
    files.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(top, path)))
      File.write(File.join(top, path), text)
      File.chmod(runnable.include?(path) ? 0o755 : 0o644, File.join(top, path))
    end
    FileUtils.mkdir_p(File.join(top, "lib"))
    File.symlink(link, File.join(top, "lib", "current"))
    Fledge::Archive.pack(top, to: File.join(dir, "#{name}.tar.gz"))
    File.join(dir, "#{name}.tar.gz")
  end

  def compare(opt_in_files, default_files = FILES, **)
    Dir.mktmpdir do |dir|
      default = archive(dir, "default", default_files)
      opt_in = archive(dir, "optin", opt_in_files, **)
      yield RuntimeComparison.new(default:, opt_in:)
    end
  end

  def test_runtimes_that_hold_the_same_files_are_the_same_whatever_their_notices_say
    compare(FILES.merge("notices/sbom.spdx.json" => "opt-in's", "notices/NOTICES.txt" => "only here")) do |comparison|
      assert_empty comparison.differences
      assert_predicate comparison, :same?
    end
  end

  def test_a_file_that_one_runtime_lacks_is_named_with_the_runtime_that_has_it
    compare(FILES.merge("lib/libcrypt.so" => "x")) do |comparison|
      assert_equal ["lib/libcrypt.so is only in the opt-in runtime"], comparison.differences.map(&:to_s)
    end
    compare(FILES.except("lib/libruby.dylib"), FILES.merge("lib/libruby.dylib" => "lib")) do |comparison|
      assert_equal ["lib/libruby.dylib is only in the default runtime"], comparison.differences.map(&:to_s)
    end
  end

  def test_a_file_whose_bytes_differ_is_named
    compare(FILES.merge("lib/libruby.dylib" => "newer")) do |comparison|
      assert_equal ["lib/libruby.dylib differs"], comparison.differences.map(&:to_s)
      refute_predicate comparison, :same?
    end
  end

  # Windows has no executable bit: it runs a file by its name.
  def test_a_file_that_one_runtime_makes_runnable_and_the_other_doesnt_is_named
    compare(FILES, runnable: []) do |comparison|
      assert_equal(Gem.win_platform? ? [] : ["bin/ruby differs"], comparison.differences.map(&:to_s))
    end
  end

  def test_a_link_to_another_file_is_named
    compare(FILES, link: "bin") do |comparison|
      assert_equal ["lib/current differs"], comparison.differences.map(&:to_s)
    end
  end

  # Xcode writes an XCFramework's libraries in no fixed order, which two
  # builds of one input show, and nothing else of the index.
  def test_an_xcframeworks_libraries_in_another_order_are_the_same_and_another_library_is_not
    path = "FledgeRuby.xcframework/Info.plist"
    default = FILES.merge(path => format(PLIST, "ios-arm64", "ios-arm64-simulator"))

    compare(FILES.merge(path => format(PLIST, "ios-arm64-simulator", "ios-arm64")), default) { |comparison| assert_predicate comparison, :same? }
    compare(FILES.merge(path => format(PLIST, "ios-arm64-simulator", "ios-x86_64")), default) { |comparison| assert_equal [path], comparison.differences.map(&:path) }
    compare(FILES.merge(path => format(PLIST, "ios-arm64-simulator", "ios-arm64").sub("XFWK", "FMWK")), default) { |comparison| assert_equal [path], comparison.differences.map(&:path) }
  end

  # An iOS runtime keeps a copy of Xcode's index for each extension's
  # XCFramework, which is as much in no fixed order.
  def test_the_copies_of_an_index_an_ios_runtime_keeps_for_its_extensions_are_read_the_same_way
    path = "FledgeRuby.xcframework/fledge.xcframeworks/etc.plist"
    default = FILES.merge(path => format(PLIST, "ios-arm64", "ios-arm64-simulator"))

    compare(FILES.merge(path => format(PLIST, "ios-arm64-simulator", "ios-arm64")), default) { |comparison| assert_predicate comparison, :same? }
    compare(FILES.merge(path => format(PLIST, "ios-arm64-simulator", "ios-arm64").sub("XFWK", "FMWK")), default) { |comparison| assert_equal [path], comparison.differences.map(&:path) }
    other = "FledgeRuby.xcframework/fledge.xcframeworks/etc.txt"
    compare(FILES.merge(other => format(PLIST, "ios-arm64-simulator", "ios-arm64")), FILES.merge(other => format(PLIST, "ios-arm64", "ios-arm64-simulator"))) { |comparison| assert_equal [other], comparison.differences.map(&:path) }
  end

  def test_an_index_that_lists_no_libraries_is_left_as_it_is
    assert_equal "<plist/>", RuntimeComparison.canonical_index("<plist/>")
  end
end
