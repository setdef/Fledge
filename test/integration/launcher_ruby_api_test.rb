# frozen_string_literal: true

require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../test_helper"
require_relative "../support/launcher_app"

# The macOS and Linux launcher's code (runtime/launcher/unix.c),
# compiled with the headers of the Ruby running these tests.
class LauncherRubyApiTest < Minitest::Test
  include LauncherApp

  # The launcher calls Ruby only through the pointers of struct
  # fledge_ruby_api (runtime/launcher/ruby_api.h), so that its code
  # needs nothing of libruby to link, as the Windows launcher, which
  # loads Ruby's DLL when it starts, needs nothing.
  def test_the_launcher_names_none_of_rubys_functions_but_through_its_table
    Dir.mktmpdir do |dir|
      object = File.join(dir, "unix.o")
      ruby = RbConfig::CONFIG
      _, err, status = Open3.capture3(@compiler, "-std=gnu11", "-I", LAUNCHER, "-isystem", ruby.fetch("rubyhdrdir"),
        "-isystem", ruby.fetch("rubyarchhdrdir"), "-c", File.join(LAUNCHER, "unix.c"), "-o", object)
      assert status.success?, err

      symbols, err, status = Open3.capture3("nm", "-u", object)
      assert status.success?, err
      assert_empty symbols.split.grep(/\A_?(?:rb|ruby)_/)
    end
  end
end
