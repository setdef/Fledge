# frozen_string_literal: true

require_relative "test_helper"
require "open3"

# .github/scripts/app-name.sh, which the delivery scripts run to find an
# app's program in the folder fledge build wrote for it.
class AppNameScriptTest < Minitest::Test
  SCRIPT = File.expand_path("../.github/scripts/app-name.sh", __dir__)

  # musl Linux's platforms have two hyphens, as Windows' do.
  def test_it_prints_the_name_before_any_platform
    [*Fledge::Platform.names, "x86_64-linux-musl", "aarch64-linux-musl"].each do |platform|
      out, status = Open3.capture2("sh", SCRIPT, "Weave-Probe-#{platform}")

      assert_equal ["Weave-Probe\n", true], [out, status.success?], platform
    end
  end
end
