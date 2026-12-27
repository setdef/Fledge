# frozen_string_literal: true

require_relative "test_helper"
require_relative "support/windowed_apps"

class WindowedAppsTest < Minitest::Test
  def test_the_fixture_opts_in_and_lists_the_appimage
    config = Fledge::Config.load(WindowedApps.opt_in)

    assert_predicate config, :opt_in_components?
    assert_includes config.installers, "appimage"
  end

  def test_the_default_copy_is_the_fixture_without_its_opt_in_and_its_appimage
    Dir.mktmpdir do |dir|
      copy = WindowedApps.default(File.join(dir, "window"))
      config = Fledge::Config.load(copy)

      refute_predicate config, :opt_in_components?
      assert_equal %w[dmg nsis deb rpm msix], config.installers
      assert_equal Fledge::Config.load(WindowedApps.opt_in).with(accept_additional_license_obligations: nil, installers: config.installers), config
      assert_path_exists File.join(copy, "icons", "icon.icns")
      assert_path_exists File.join(copy, "main.rb")
    end
  end
end
