# frozen_string_literal: true

require_relative "../test_helper"
require "open3"

# .github/scripts/ruby-pin.sh, which tells CI's setup which Ruby to
# install, run as a shell script; the rest of the contributor tools'
# pins are test/contributor_tools_test.rb's.
class RubyPinTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  # setup-ruby names Ruby's master head, where mise names it ruby-dev.
  def test_ruby_pin_takes_head_for_ruby_dev_on_every_system
    script = File.join(ROOT, ".github", "scripts", "ruby-pin.sh")
    { "Linux" => "head", "macOS" => "head", "Windows" => "head" }.each do |os, expected|
      out, status = Open3.capture2({ "RUNNER_OS" => os }, "sh", script, chdir: ROOT)

      assert status.success?, "ruby-pin.sh failed on #{os}"
      assert_equal "#{expected}\n", out
    end
  end
end
