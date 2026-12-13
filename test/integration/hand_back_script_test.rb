# frozen_string_literal: true

require_relative "../test_helper"
require "fileutils"
require "open3"
require "tmpdir"

# .github/scripts/hand-back.sh, run as a subprocess with a chown that writes
# down what it was asked to change, since a test's account cannot give files
# to another one.
class HandBackScriptTest < Minitest::Test
  SCRIPT = File.expand_path("../../.github/scripts/hand-back.sh", __dir__)

  FAKE_CHOWN = <<~SH
    #!/bin/sh
    echo "$@" >"DIR/chown.args"
  SH

  def setup
    skip "the workflow's script runs on Linux, with sh" if Gem.win_platform?
  end

  # The arguments the script gives chown, or nil when it never ran chown.
  def chowned(owner, *paths)
    Dir.mktmpdir("hand-back") do |dir|
      File.write(File.join(dir, "chown"), FAKE_CHOWN.sub("DIR", dir), perm: 0o755)
      env = { "PATH" => "#{dir}:#{ENV.fetch('PATH')}", "FLEDGE_OWNER" => owner }
      _out, err, status = Open3.capture3(env, "sh", SCRIPT, *paths)
      assert_predicate status, :success?, err
      File.read(File.join(dir, "chown.args")).split if File.exist?(File.join(dir, "chown.args"))
    end
  end

  def test_it_gives_each_path_to_the_owner_without_following_a_link
    assert_equal %w[-hR 1001:118 /fledge /cache/fledge], chowned("1001:118", "/fledge", "/cache/fledge")
  end

  # Under rootless podman a container's root is the account, and a chown to
  # the account's ID, which inside a user namespace is another user's,
  # would take its files away. Giving them to root takes them from the
  # subordinate IDs of the container's other users instead.
  def test_it_gives_each_path_to_root_with_no_owner
    assert_equal %w[-hR 0:0 /fledge /cache/fledge], chowned(nil, "/fledge", "/cache/fledge")
    assert_equal %w[-hR 0:0 /fledge], chowned("", "/fledge")
  end
end
