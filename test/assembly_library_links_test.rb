# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/assembly"

# The app's shared libraries without symbolic links, in a lib folder laid
# out as each system's runtime lays it out.
class AssemblyLibraryLinksTest < Minitest::Test
  include AssemblyHelpers

  def test_the_built_app_holds_its_libruby_under_no_link
    unix!
    Dir.mktmpdir do |dir|
      extra = [
        Fledge::Entry.file("lib/libruby.so.4.1.0", "ELF"),
        Fledge::Entry.symlink("lib/libruby.so", "libruby.so.4.1.0"),
        Fledge::Entry.symlink("lib/libruby.so.4.1", "libruby.so.4.1.0"),
      ]

      assemble(dir, FakeApp.write(dir), runtime: FakeRuntime.write(dir, LINUX, extra:))

      lib = File.join(dir, "dist", "Hello-x86_64-linux", "lib")
      assert_equal %w[libruby.so libruby.so.4.1], Dir.children(lib).grep(/libruby/).sort
      assert_empty(Dir.children(lib).grep(/libruby/).select { |name| File.symlink?(File.join(lib, name)) })
    end
  end

  def lib_after(real, links)
    skip "a Unix runtime's symbolic links are made on macOS or Linux" if Gem.win_platform?
    Dir.mktmpdir do |lib|
      File.write(File.join(lib, real), "ELF")
      links.each { |link| File.symlink(real, File.join(lib, link)) }

      Fledge::Assembly::LibraryLinks.new(lib).unlink

      assert_empty(Dir.children(lib).select { |name| File.symlink?(File.join(lib, name)) })
      Dir.children(lib).sort.to_h { |name| [name, File.read(File.join(lib, name))] }
    end
  end

  def test_linuxs_library_takes_the_name_it_gives_itself_and_a_linker_script_the_linkers
    assert_equal({ "libruby.so" => "INPUT(libruby.so.4.1)\n", "libruby.so.4.1" => "ELF" },
      lib_after("libruby.so.4.1.0", %w[libruby.so libruby.so.4.1]))
  end

  def test_macoss_library_keeps_its_name_and_loses_the_linkers
    assert_equal({ "libruby.4.1.dylib" => "ELF" }, lib_after("libruby.4.1.dylib", %w[libruby.dylib]))
  end

  # A version before .dylib is part of the name a library gives itself, and
  # no name a linker searches for.
  def test_macoss_versioned_link_is_the_name_the_library_takes
    assert_equal({ "libz.1.dylib" => "ELF" }, lib_after("libz.1.3.1.dylib", %w[libz.dylib libz.1.dylib]))
  end

  def test_every_linked_library_is_left_under_its_own_name
    skip "a Unix runtime's symbolic links are made on macOS or Linux" if Gem.win_platform?
    Dir.mktmpdir do |lib|
      { "libgmp.so.10.5.0" => %w[libgmp.so libgmp.so.10], "libz.so.1.3.1" => %w[libz.so libz.so.1 libz.so.1.3] }.each do |real, links|
        File.write(File.join(lib, real), real)
        links.each { |link| File.symlink(real, File.join(lib, link)) }
      end

      Fledge::Assembly::LibraryLinks.new(lib).unlink

      assert_equal %w[libgmp.so libgmp.so.10 libz.so libz.so.1], Dir.children(lib).sort
      assert_equal ["INPUT(libgmp.so.10)\n", "libgmp.so.10.5.0"], %w[libgmp.so libgmp.so.10].map { |name| File.read(File.join(lib, name)) }
    end
  end

  def test_a_lib_folder_with_no_links_is_left_as_it_is
    Dir.mktmpdir do |lib|
      File.write(File.join(lib, "libruby.so.4.1"), "ELF")

      Fledge::Assembly::LibraryLinks.new(lib).unlink

      assert_equal ["libruby.so.4.1"], Dir.children(lib)
    end
  end
end
