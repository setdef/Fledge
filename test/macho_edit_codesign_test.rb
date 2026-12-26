# frozen_string_literal: true

require_relative "test_helper"
require "open3"

# What Apple's codesign says of the files Fledge::MachoEdit changes, which
# Apple silicon runs only when their signatures hold. The files are built
# with Xcode's clang and signed by codesign, as a developer's computer
# builds and signs the libraries an app ships.
class MachoEditCodesignTest < Minitest::Test
  def setup
    skip "clang and codesign come with a Mac's Xcode command line tools" unless RUBY_PLATFORM.include?("darwin")

    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
  end

  def run!(*command)
    output, status = Open3.capture2e(*command)
    raise output unless status.success?

    output
  end

  # A bundle for +arch+ that codesign signed as +identifier+, with a run
  # path to Homebrew's folder.
  def signed(arch, identifier)
    source = File.join(@dir, "gem.c")
    path = File.join(@dir, "#{arch}.bundle")
    File.write(source, "void fixture(void) {}\n")
    run!("clang", "-arch", arch, "-bundle", source, "-Wl,-rpath,/opt/homebrew/lib", "-o", path)
    run!("codesign", "--force", "--sign", "-", "--identifier", identifier, path)
    File.binread(path)
  end

  def assert_verified(content, identifier)
    path = File.join(@dir, "edited.bundle")
    File.binwrite(path, content)

    run!("codesign", "--verify", "--strict", path)
    assert_includes run!("codesign", "--display", "--verbose", path), "Identifier=#{identifier}\n"
  end

  # The build phase of an iOS project gives each library an install name with
  # install_name_tool, which signs again only a file the linker signed, and
  # a build for the Simulator signs nothing else.
  def test_a_file_the_linker_signed_is_still_one_install_name_tool_signs_again
    source = File.join(@dir, "gem.c")
    path = File.join(@dir, "gem.dylib")
    File.write(source, "const char *where(void) { return __FILE__; }\n")
    run!("clang", "-arch", "arm64", "-dynamiclib", source, "-Wl,-headerpad_max_install_names", "-o", path)

    File.binwrite(path, Fledge::HiddenFolders.new([@dir]).hide(File.binread(path), name: "gem.dylib"))
    refute_includes File.binread(path), @dir
    run!("install_name_tool", "-id", "@rpath/gem.framework/gem", path)

    run!("codesign", "--verify", "--strict", path)
  end

  def test_an_edited_file_that_codesign_signed_keeps_its_identifier_and_verifies
    %w[arm64 x86_64].each do |arch|
      edited, = Fledge::MachoEdit.delete_run_paths(signed(arch, "com.example.gem"), name: "gem.bundle") { true }

      assert_verified(edited, "com.example.gem")
    end
  end
end
