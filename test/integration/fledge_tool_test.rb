# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/fledge_folder"
require "open3"
require "rbconfig"

# The Fledge that build-tools puts in an app
# (Fledge::Assembly::FledgeTool), written out and run by the Ruby running
# these tests, with a RubyGems home that holds none of Fledge's gems, as
# an app's doesn't. test/integration/fledge_app_test.rb runs it as an
# app does.
class FledgeToolTest < Minitest::Test
  def test_the_copy_runs_with_its_own_gems_and_refuses_as_fledge_does
    Dir.mktmpdir do |dir|
      program = written(dir)
      project = File.join(dir, "project")
      FileUtils.mkdir_p(project)
      File.write(File.join(project, "fledge.kdl"), "bogus\n")

      assert_equal ["fledge #{Fledge::VERSION}\n", "", 0], run_copy(dir, program, "--version")
      out, err, status = run_copy(dir, program, "build", project)

      assert_equal ["", 1], [out, status]
      assert_match(%r{\Afledge build: #{Regexp.escape(project)}/fledge\.kdl: bogus is not a node}, err)
    end
  end

  # The copy's main.rb, in +dir+.
  private def written(dir)
    launcher = File.join(dir, "launcher")
    File.write(launcher, "")
    tool = Fledge::Assembly::FledgeTool.new(FledgeFolder.write(dir))
    tool.entries(launcher:, program: "fledge").each { |entry| entry.write_into(dir) }
    File.join(dir, "tools", "fledge", "app", "main.rb")
  end

  # What +program+, run with these arguments, writes and exits with, when
  # RubyGems' folders hold nothing and no setting of this process's Ruby
  # reaches it.
  private def run_copy(dir, program, *)
    gems = File.join(dir, "no gems")
    environment = ENV.to_h.reject { |name, _| name.start_with?("RUBY", "GEM_", "BUNDLE_", "BUNDLER_") }
      .merge("GEM_HOME" => gems, "GEM_PATH" => gems)
    out, err, status = Open3.capture3(environment, RbConfig.ruby, program, *, unsetenv_others: true)
    [out, err, status.exitstatus]
  end
end
