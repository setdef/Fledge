# frozen_string_literal: true

require_relative "test_helper"
require_relative "../tasks/runtime_builder"

# The folder of Fledge's C that the iOS runtime holds as source, which an
# app's Xcode project compiles: nothing it includes is outside it.
class RuntimeBuilderIosTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def test_the_source_folder_holds_every_header_its_files_include_by_name
    RuntimeBuilder::IOS.new(builder: nil, build_dir: @dir).sources(@dir)

    folder = File.join(@dir, "FledgeRuby")
    files = Dir.children(folder)
    included = Dir.glob("*.{c,h}", base: folder).flat_map { |name| File.read(File.join(folder, name)).scan(/^\s*#\s*include\s+"([^"]+)"/).flatten }
    assert_empty included.uniq - files
    assert_includes files, "module.modulemap"
    assert_includes files, "exports.txt"
    assert_equal "fledge_ruby.h", File.read(File.join(folder, "module.modulemap"))[/header "([^"]+)"/, 1]
  end
end
