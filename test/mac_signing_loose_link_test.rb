# frozen_string_literal: true

require_relative "test_helper"

# The links of a bundle that codesign's strict check refuses, which it accepts
# by a whole path only into a few folders of the computer's.
# test/integration/mac_signing_test.rb has the real codesign.
class MacSigningLooseLinkTest < Minitest::Test
  def setup
    @dir = File.realpath(Dir.mktmpdir)
    @bundle = File.join(@dir, "A.app")
    FileUtils.mkdir_p([@bundle, File.join(@dir, "Shared", "Fonts"), File.join(@dir, "Own")])
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def link(name, target) = File.symlink(target, File.join(@bundle, name))

  def loose = Fledge::MacSigning::LooseLink.all(@bundle, shared: ["#{@dir}/Shared/"]).map { |link| File.basename(link.path) }.sort

  def test_a_link_by_a_whole_path_into_a_shared_folder_is_not_one
    link("fonts", File.join(@dir, "Shared", "Fonts"))

    assert_empty loose
  end

  def test_a_link_by_a_whole_path_to_anything_else_is_one
    { "own" => "Own", "shared" => "Shared", "back" => "Shared/../Own", "gone" => "Shared/nothing" }.each { |name, to| link(name, File.join(@dir, to)) }

    assert_equal %w[back gone own shared], loose
  end

  def test_a_relative_link_that_leads_out_is_one_even_into_a_shared_folder
    link("fonts", "../Shared/Fonts")

    assert_equal %w[fonts], loose
  end

  def test_macos_shares_its_system_and_library_folders
    assert_equal %w[/System/ /Library/], Fledge::MacSigning::LooseLink::SHARED
  end
end
