# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "rbconfig"

# Which files the check that signatures and implementations agree reads
# (tasks/rbs_parity.rb), run as rake rbs:parity runs it, in a repository
# of its own.
class RbsParityTest < Minitest::Test
  SCRIPT = File.expand_path("../tasks/rbs_parity.rb", __dir__)

  # A file nobody has run git add on may be half written, and the check
  # before a push leaves it out.
  def test_a_file_git_does_not_track_is_neither_loaded_nor_read
    Dir.mktmpdir do |root|
      write(root, "lib/held.rb" => "module Held\nend\n", "sig/held.rbs" => "module Held\nend\n")
      assert system("git", "init", "-q", chdir: root)
      assert system("git", "add", "lib", "sig", chdir: root)
      write(root, "lib/loose.rb" => "raise \"never loaded\"\n", "sig/loose.rbs" => "module Loose\n  def self.x: () -> void\nend\n")

      out, status = Open3.capture2e(RbConfig.ruby, SCRIPT, "--sig", "sig", "--lib", "lib", chdir: root)

      assert status.success?, out
    end
  end

  private def write(root, files)
    files.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.write(File.join(root, path), text)
    end
  end
end
