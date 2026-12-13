# frozen_string_literal: true

require_relative "test_helper"
require "open3"

# That Fledge::InstallNameTool signs what it edits again. A file that
# codesign signed has an invalid signature after an edit, which
# install_name_tool mends only for a file the linker signed itself, so
# the file here is signed with codesign, as the carried libraries and
# the files of a gem that something else signed are.
class InstallNameToolTest < Minitest::Test
  def setup
    skip "clang, install_name_tool, and codesign come with a Mac's Xcode command line tools" unless %w[clang install_name_tool codesign].all? do |tool|
      ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? { |folder| File.executable?(File.join(folder, tool)) }
    end

    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir) if @dir
  end

  def run!(*command)
    output, status = Open3.capture2e(*command)
    raise output unless status.success?
  end

  def test_an_edited_file_that_codesign_signed_is_signed_again
    source = File.join(@dir, "gem.c")
    path = File.join(@dir, "gem.bundle")
    File.write(source, "void fixture(void) {}\n")
    run!("clang", "-bundle", source, "-Wl,-rpath,/opt/homebrew/lib", "-o", path)
    run!("codesign", "--force", "--sign", "-", path)

    edited = File.join(@dir, "edited.bundle")
    File.binwrite(edited, Fledge::InstallNameTool.edit(File.binread(path), "-delete_rpath", "/opt/homebrew/lib", name: "gem.bundle"))

    _, status = Open3.capture2e("codesign", "--verify", "--strict", edited)
    assert_predicate status, :success?
  end
end
