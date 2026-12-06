# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/launcher_app"

# What the macOS and Linux launcher (runtime/launcher/unix.c), compiled
# with the Ruby running these tests, does when Bundler cannot set up the
# app's gems, against what bundle exec does in the same app folder.
class LauncherSetupFailureTest < Minitest::Test
  include LauncherApp

  # A Gemfile that has moved past its lockfile, which Bundler, frozen as
  # the app's .bundle/config makes it, refuses by raising.
  GEMFILE = "source \"https://rubygems.org\"\ngem \"rake\"\n"

  # The version of the Bundler in Ruby's library, which the launcher loads
  # for an app whose fledge.cfg names none, and which BUNDLED WITH names
  # here, so that bundle exec runs it too.
  def rubys_bundler
    File.read(File.join(RbConfig::CONFIG.fetch("rubylibdir"), "bundler", "version.rb"))[/VERSION = "([^"]+)"/, 1]
  end

  def lockfile
    "GEM\n  remote: https://rubygems.org/\n  specs:\n\nPLATFORMS\n  ruby\n  #{Gem::Platform.local}\n\nDEPENDENCIES\n\n" \
      "BUNDLED WITH\n  #{rubys_bundler}\n"
  end

  # A report with each frame's folder dropped, since the launcher loads
  # the Bundler in Ruby's library and bundle exec the Bundler gem, ended
  # at the frame of bundler/setup: past it, bundle exec's report has
  # Ruby's require for -r, and the launcher's the code it evaluates.
  def through_setup(report)
    lines = report.lines.map { |line| line.gsub(%r{(?<=\s|\A)\S*/(?=[^/\s]+:\d+:in )}, "") }
    last = lines.index { |line| line.include?("setup.rb:") && line.include?("<top (required)>") }
    assert last, report
    lines.first(last + 1)
  end

  # Under bundle exec, bundler/setup raises while Ruby starts, and Ruby
  # reports the error as it reports every one it doesn't rescue: where it
  # was raised, its message and class, and its backtrace, and exits with
  # status 1. The launcher's report and status are the same.
  def test_the_launcher_reports_the_error_that_stops_bundler_as_bundle_exec_does
    Dir.mktmpdir do |dir|
      files = { "Gemfile" => GEMFILE, "Gemfile.lock" => lockfile, ".bundle/config" => Fledge::Bundle::SETTINGS }
      program = compile_app(dir, "puts :ran\n", config: "gemfile = Gemfile\n", files:)
      app = File.join(File.dirname(program), "app")
      # A developer's bundle exec has no .bundle/config that says
      # version: system, which would keep it on the newest Bundler, so
      # this one takes the app's frozen setting from its environment.
      env = {
"PATH" => ENV.fetch("PATH"),
"HOME" => dir,
"BUNDLER_VERSION" => rubys_bundler,
"BUNDLE_APP_CONFIG" => File.join(dir, "none"),
"BUNDLE_FROZEN" => "true",
}
      bundle_exec = Open3.capture3(env, RbConfig.ruby, File.join(RbConfig::CONFIG.fetch("bindir"), "bundle"), "exec", "ruby", "main.rb",
        unsetenv_others: true, chdir: app)

      out, err, status = run_for(program, seconds: 60, chdir: app)

      assert_equal ["", 1], [out, status.exitstatus], err
      assert_equal ["", 1], [bundle_exec[0], bundle_exec[2].exitstatus], bundle_exec[1]
      assert_includes err, "(Bundler::ProductionError)"
      assert_equal through_setup(bundle_exec[1]), through_setup(err)
    end
  end
end
