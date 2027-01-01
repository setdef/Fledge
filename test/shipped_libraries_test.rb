# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/binaries"

# What a macOS app ships from the developer's computer when its
# project lists libraries under macos: shipped_libraries
# (Fledge::ShippedLibraries): which files it finds where dyld would, what
# it refuses, and which of the needs of the gems' files and of the copies
# it changes. The files are the test catalog's (test/support/binaries.rb),
# placed in a folder that stands in for this computer's root, so that a
# path such as /opt/homebrew/opt/libxml2/lib names a file the test wrote.
# test/integration/shipped_libraries_test.rb rewrites real files with
# install_name_tool and runs the app.
class ShippedLibrariesTest < Minitest::Test
  LIBXML2 = "/opt/homebrew/opt/libxml2/lib/libxml2.2.dylib"

  def setup
    @root = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@root) if @root
  end

  # A gem's extension, as nokogiri's built against Homebrew's libxml2
  # names it: by its absolute path, beside a library of the gem's own and
  # two of the system's.
  def gem_file
    Binaries.macho(needed: [
      "/usr/lib/libSystem.B.dylib",
      "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation",
      "@loader_path/../ports/libpq.5.dylib",
      LIBXML2,
    ])
  end

  # Writes +content+ at +path+ on the stand-in computer.
  def place(path, content)
    full = File.join(@root, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.binwrite(full, content)
  end

  def shipped(names, files)
    Fledge::ShippedLibraries.new(names, files:, platform: Fledge::Platform.find("arm64-darwin"), root: @root)
  end

  def test_a_listed_library_is_copied_and_each_file_that_needs_it_is_pointed_at_the_copy
    place(LIBXML2, Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib]))
    plan = shipped(["libxml2.2.dylib"], {
      "lib/ruby/gems/4.1.0/gems/xml-1.0/lib/xml.bundle" => gem_file,
      "lib/ruby/gems/4.1.0/gems/xml-1.0/lib/xml.rb" => "require 'xml.bundle'\n",
      "app/gems/xml/lib/xml.bundle" => gem_file,
    })

    assert_empty plan.problems
    assert_equal({ "libxml2.2.dylib" => LIBXML2 }, plan.sources)
    assert_equal({
      "lib/ruby/gems/4.1.0/gems/xml-1.0/lib/xml.bundle" => [[LIBXML2, "@loader_path/../../../../../../shipped/libxml2.2.dylib"]],
      "app/gems/xml/lib/xml.bundle" => [[LIBXML2, "@loader_path/../../../../lib/shipped/libxml2.2.dylib"]],
    }, plan.changes)
  end

  # The app that Fledge is in ships libraries that its project chose to.
  def test_a_library_of_an_app_is_taken_before_the_computers_with_what_it_needs_there
    ["/opt/homebrew/opt/libxml2/lib/libxml2.2.dylib", "/engine/lib/shipped/libxml2.2.dylib"].each do |path|
      place(path, Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @loader_path/libraylib.600.dylib]))
      place("#{File.dirname(path)}/libraylib.600.dylib", Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], install_name: "@rpath/libraylib.600.dylib"))
    end

    plan = Fledge::ShippedLibraries.new(["libxml2.2.dylib", "libraylib.600.dylib"], files: { "lib/xml/xml.bundle" => gem_file },
      platform: Fledge::Platform.find("arm64-darwin"), held: "/engine/lib/shipped", root: @root)

    assert_empty plan.problems
    assert_equal ["/engine/lib/shipped"], plan.sources.values.map { |path| File.dirname(path) }.uniq
  end

  # dylibbundler, delocate, and PyInstaller follow a library's own needs
  # without being asked; the project names each one here, so that the
  # app ships nothing its developer did not choose, and one build names
  # every one left out, with the list to write.
  def test_every_library_a_shipped_one_needs_must_be_listed_and_one_build_names_them_all
    place(LIBXML2, Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @loader_path/libraylib.600.dylib]))
    place("/opt/homebrew/opt/libxml2/lib/libraylib.600.dylib", Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], install_name: "@rpath/libraylib.600.dylib"))
    files = { "lib/xml/xml.bundle" => gem_file }

    assert_equal [
      "libxml2.2.dylib, which the app ships from #{LIBXML2}, needs @loader_path/libraylib.600.dylib, which is " \
        "/opt/homebrew/opt/libxml2/lib/libraylib.600.dylib on this computer and which neither macOS nor Fledge's runtime provides. " \
        "If you may distribute it too, list it in fledge.kdl as accept-additional-license-obligations { libraries \"libxml2.2.dylib\" \"libraylib.600.dylib\" }.",
    ], shipped(["libxml2.2.dylib"], files).problems

    both = shipped(["libxml2.2.dylib", "libraylib.600.dylib"], files)
    assert_empty both.problems
    assert_equal ["libraylib.600.dylib", "libxml2.2.dylib"], both.sources.keys.sort
    assert_equal({ "lib/xml/xml.bundle" => [[LIBXML2, "@loader_path/../shipped/libxml2.2.dylib"]] }, both.changes,
      "the copy of libxml2 already names libraylib beside itself, so it is left as it is")
  end

  def test_a_listed_library_this_computer_lacks_where_dyld_would_look_is_refused
    assert_equal [
      "lib/xml/xml.bundle needs #{LIBXML2}, which fledge.kdl's accept-additional-license-obligations libraries has the app ship, but this computer has no " \
        "file there, so there is nothing to copy. Install it, or build the gem so that it names the library where it is.",
    ], shipped(["libxml2.2.dylib"], { "lib/xml/xml.bundle" => gem_file }).problems

    rpath = shipped(["libffi.dylib"], { "lib/ffi/ffi_c.bundle" => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @rpath/libffi.dylib]) })
    assert_equal [
      "lib/ffi/ffi_c.bundle needs @rpath/libffi.dylib, which fledge.kdl's accept-additional-license-obligations libraries has the app ship, but none of " \
        "the run paths dyld would search for it on this computer (it has none) leads to a file, so there is nothing to copy. Install " \
        "it, or build the gem so that it names the library where it is.",
    ], rpath.problems
  end

  def test_a_library_for_another_processor_or_a_newer_macos_than_the_apps_is_refused
    place(LIBXML2, Binaries.macho(needed: [], minos: "15.0", cpu: "x86_64"))
    assert_equal [
      "libxml2.2.dylib, which the app is to ship from #{LIBXML2}, has no code for arm64, the processor of the app's Ruby, so the " \
        "app could not load it. Ship a build of it for arm64.",
    ], shipped(["libxml2.2.dylib"], { "lib/xml/xml.bundle" => gem_file }).problems

    place(LIBXML2, Binaries.macho(needed: [], minos: "27.0"))
    assert_equal [
      "libxml2.2.dylib, which the app is to ship from #{LIBXML2}, needs macOS 27.0, and the app for arm64-darwin runs on macOS 26.0 " \
        "and later. To have the app need macOS 27.0, write macos { minimum-version \"27.0\" } in fledge.kdl. " \
        "Otherwise ship a build of it made for macOS 26.0, such as one compiled with MACOSX_DEPLOYMENT_TARGET=26.0.",
    ], shipped(["libxml2.2.dylib"], { "lib/xml/xml.bundle" => gem_file }).problems
  end

  def test_a_listed_library_nothing_needs_is_refused
    place(LIBXML2, Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib]))
    plan = shipped(["libxml2.2.dylib", "libextra.dylib"], { "lib/xml/xml.bundle" => gem_file })

    assert_empty plan.problems
    assert_equal [
      "fledge.kdl's accept-additional-license-obligations libraries lists libextra.dylib, which none of the gems' compiled files, nor the libraries the " \
        "app ships, needs. Remove it.",
    ], plan.unused
  end

  # The plan doesn't read a library that is missing, unfit for the app, or not
  # listed, so it can't tell what that one needs, and a refusal for one calls
  # no listed library unused.
  def test_a_refused_library_leaves_no_listed_one_called_unused
    inner = "#{File.dirname(LIBXML2)}/libraylib.600.dylib"
    {
      "missing" => {},
      "for another processor" => { LIBXML2 => Binaries.macho(needed: [], minos: "15.0", cpu: "x86_64") },
      "for a newer macOS" => { LIBXML2 => Binaries.macho(needed: [], minos: "27.0") },
      "needs an unlisted one" => {
        LIBXML2 => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib @loader_path/libraylib.600.dylib]),
        inner => Binaries.macho(needed: %w[/usr/lib/libSystem.B.dylib], install_name: "@rpath/libraylib.600.dylib"),
      },
    }.each do |reason, placed|
      FileUtils.rm_rf(File.join(@root, "opt"))
      placed.each { |path, content| place(path, content) }
      plan = shipped(["libxml2.2.dylib", "libextra.dylib"], { "lib/xml/xml.bundle" => gem_file })

      assert_equal [1, []], [plan.problems.size, plan.unused], reason
    end
  end

  def test_nothing_listed_ships_nothing
    plan = shipped([], { "lib/xml/xml.bundle" => gem_file })
    assert_equal [[], [], {}, {}], [plan.problems, plan.unused, plan.sources, plan.changes]
  end
end
