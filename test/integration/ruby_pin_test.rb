# frozen_string_literal: true

require_relative "../test_helper"
require "open3"
require "yaml"

# .github/scripts/ruby-pin.sh, which tells CI's setup which Ruby to
# install, run as a shell script; the rest of the contributor tools'
# pins are test/contributor_tools_test.rb's.
class RubyPinTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  # setup-ruby installs the pin itself on Linux and macOS, and, since
  # RubyInstaller publishes no preview, its head build on Windows.
  def test_ruby_pin_takes_the_pin_except_head_for_a_preview_on_windows
    pin = YAML.safe_load_file(File.join(ROOT, "runtime", "sources.yml")).dig("ruby", "version")

    { "Linux" => pin, "macOS" => pin, "Windows" => "head" }.each do |os, expected|
      out, status = Open3.capture2({ "RUNNER_OS" => os }, "sh", script, chdir: ROOT)

      assert status.success?, "ruby-pin.sh failed on #{os}"
      assert_equal "#{expected}\n", out
    end
  end

  def script = File.join(ROOT, ".github", "scripts", "ruby-pin.sh")
end
