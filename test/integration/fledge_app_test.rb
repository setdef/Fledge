# frozen_string_literal: true

require_relative "../test_helper"
require_relative "../support/shared_builds"
require_relative "../../tasks/fledge_app"
require "open3"
require "stringio"

# Fledge built as a Fledge app from this checkout (tasks/fledge_app.rb),
# on the runtime the other integration tests build on, and that app's
# fledge building examples/hello on a computer whose PATH leads to no
# Ruby, Bundler, or compiler.
#
# It needs the runtime, as test/integration/native_build_test.rb finds it,
# and a compiler for the gems of Fledge's Gemfile.lock that compile. Without a
# runtime it skips, unless FLEDGE_REQUIRE_RUNTIME is set, as CI sets it.
class FledgeAppBuildTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def setup
    @platform = Fledge::Platform.local
    @runtimes = ENV.fetch("FLEDGE_RUNTIME_DIR", File.join(ROOT, "tmp", "runtime"))
    name = Fledge::Runtimes.file_name(@platform)
    need("no #{name} in #{@runtimes}; run bundle exec rake runtime") unless File.file?(File.join(@runtimes, name))
  rescue Fledge::Error => e
    need(e.message)
  end

  def need(message)
    flunk message if ENV["FLEDGE_REQUIRE_RUNTIME"]
    skip message
  end

  def test_the_app_contains_the_gems_files_and_none_of_the_development_groups_gems
    app = built

    assert_equal "exe/fledge", File.read(File.join(app, "fledge.cfg"))[/^entry = (.*)$/, 1]
    assert_path_exists File.join(app, "app", "lib", "fledge", "cli.rb")
    refute_path_exists File.join(app, "app", "test")
    gems = Dir.glob("**/gems/*/", base: app).map { |path| File.basename(path) }
    assert(gems.any? { |gem| gem.start_with?("kdl-") }, gems.inspect)
    assert_empty gems.grep(/\A(rubocop|steep|minitest-6\.0)/)
  end

  def test_the_apps_fledge_prints_its_version_with_no_ruby_in_reach
    out, status = Open3.capture2e(bare, fledge, "--version", unsetenv_others: true)

    assert_equal [0, "fledge #{Fledge::VERSION}\n"], [status.exitstatus, out]
  end

  def test_the_apps_fledge_builds_an_app_that_runs_with_no_ruby_in_reach
    Dir.mktmpdir do |dir|
      project = File.join(dir, "hello")
      FileUtils.cp_r(File.join(ROOT, "examples", "hello"), project)
      env = bare.merge("FLEDGE_RUNTIME_DIR" => @runtimes, "FLEDGE_RUNTIME_DIR_UNCHECKED" => "1", "XDG_CACHE_HOME" => File.join(dir, "cache"))

      out, err, status = Open3.capture3(env, fledge, "build", "--out", File.join(dir, "dist"), project, unsetenv_others: true)
      assert_equal 0, status.exitstatus, err
      assert_equal "#{File.join(dir, 'dist', "Hello-#{@platform}#{@platform.archive_extension}")}\n", out.lines.first

      hello, ran = Open3.capture2e(bare, File.join(dir, "dist", "Hello-#{@platform}", @platform.executable("Hello")), unsetenv_others: true)
      assert_equal 0, ran.exitstatus, hello
      assert_match(/\AHello from Ruby 4\.1\.\d+ on /, hello)
    end
  end

  # The app's fledge program.
  private def fledge = File.join(built, @platform.executable("fledge"))

  # The environment of a computer with none of the developer's tools but
  # the system's: on Windows, its PATH leads to Windows alone, whose
  # System32 has tar.
  private def bare
    temporary = ENV.slice("TMPDIR", "TEMP", "TMP")
    return temporary.merge("PATH" => "/usr/bin:/bin:/usr/sbin:/sbin") unless @platform.windows?

    root = ENV.fetch("SystemRoot")
    temporary.merge("SystemRoot" => root, "PATH" => File.join(root, "System32"))
  end

  # The folder fledge build wrote for Fledge's project, built once for
  # every test of the run (SharedBuilds), in the folder FLEDGE_APP_OUT
  # names when it is set, as ci.yml sets it to keep the app it tested.
  private def built
    SharedBuilds.current.fetch("fledge_app #{@platform}") do |work|
      err = StringIO.new
      env = ENV.to_h.merge("FLEDGE_RUNTIME_DIR" => @runtimes, "XDG_CACHE_HOME" => File.join(work, "cache"))
      out = ENV.fetch("FLEDGE_APP_OUT") { File.join(work, "dist") }
      status = FledgeApp.build(root: ROOT, work:, out:, env:, out_io: StringIO.new, err:)

      assert_equal 0, status, err.string
      [File.join(out, "fledge-#{@platform}")]
    end.first
  end
end
