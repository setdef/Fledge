# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "tmpdir"
require_relative "../tasks/ci_plan"

# Which of ci.yml's checks a leg does (tasks/ci_plan.rb), from the commits
# a push brought, in a repository of the test's own, and from earlier
# runs, which a stand-in answers.
class CIPlanTest < Minitest::Test
  # A digest for each check: its name, so that a marker names the check.
  class Inputs
    def digest(check) = "d-#{check}"
  end

  # The earlier runs a check passed in, by the check's marker.
  class Passed
    def initialize(runs) = @runs = runs
    def run_for(marker) = @runs[marker]
  end

  SOURCES = "ruby-build:\n  ruby:\n    url: https://example.com/snapshot-master-20261130.tar.gz\nzlib:\n  url: https://zlib.net/zlib-1.3.1.tar.gz\n"
  CHANGELOG = "# Changelog\n\n## [Unreleased]\n\n### Added\n\n- One thing.\n\n## [0.1.0] - 2026-01-01\n\n- Old.\n"

  def setup
    @dir = Dir.mktmpdir
    git("init", "-q")
    git("config", "user.email", "test@example.com")
    git("config", "user.name", "Test")
    write("runtime/sources.yml", SOURCES)
    write("CHANGELOG.md", CHANGELOG)
    write("examples/hello/main.rb", "puts 1\n")
    commit("before")
    commit("the push", allow_empty: true)
  end

  def teardown = FileUtils.rm_rf(@dir)

  def test_a_new_snapshot_of_rubys_master_moves_ruby_and_runs_ruby_spec
    write("runtime/sources.yml", SOURCES.sub("20261130", "20261207"))
    commit("move")

    assert plan.ruby_moved?
    assert plan.ruby_spec?
  end

  def test_another_pin_moves_nothing
    write("runtime/sources.yml", SOURCES.sub("1.3.1", "1.3.2"))
    commit("zlib")

    refute plan.ruby_moved?
    refute plan.ruby_spec?
  end

  def test_a_change_to_ruby_specs_pins_runs_ruby_spec
    write("tasks/ruby_spec.rb", "# pins\n")
    commit("spec")

    assert plan.ruby_spec?
  end

  def test_an_entry_added_under_unreleased_makes_the_run_releasing_and_a_breaking_one_breaking
    write("CHANGELOG.md", CHANGELOG.sub("- One thing.\n", "- One thing.\n- Another.\n"))
    commit("entry")

    assert plan.releasing?
    refute plan.breaking?
    write("CHANGELOG.md", CHANGELOG.sub("- One thing.\n", "- One thing.\n- **Breaking:** A third.\n"))
    commit("breaking")

    assert plan.breaking?
  end

  def test_a_release_commit_is_releasing
    commit("chore: release 0.2.0", allow_empty: true)

    assert plan.release?
    assert plan.releasing?
  end

  def test_the_apps_are_those_whose_files_changed
    write("examples/hello/main.rb", "puts 2\n")
    write("test/fixtures/console/main.rb", "puts 3\n")
    write("lib/fledge.rb", "# no app\n")
    commit("apps")

    assert_equal %w[examples/hello test/fixtures/console], plan.apps
  end

  def test_a_breaking_release_builds_hello_too
    write("CHANGELOG.md", CHANGELOG.sub("- One thing.\n", "- One thing.\n- **Breaking:** Gone.\n"))
    commit("breaking")

    assert_equal %w[examples/hello], plan.apps
  end

  # An example that locks a gem from outside its folder is built by no
  # run (issue 323), whatever changed; a fixture's gem server, written
  # for the tests, is the fixture's own.
  def test_no_example_that_locks_a_third_partys_gem_is_built
    write("examples/sinatra/Gemfile.lock", "GEM\n  remote: https://rubygems.org/\n  specs:\n    rack (3.2.9)\n")
    write("examples/game/Gemfile.lock", "PATH\n  remote: ../../tmp/lota\n  specs:\n    lota (0.0.1)\n")
    write("examples/local/Gemfile.lock", "PATH\n  remote: gems/own\n  specs:\n    own (1.0.0)\n")
    write("test/fixtures/served/Gemfile.lock", "GEM\n  remote: https://gems.fledge.invalid/\n  specs:\n    relay (1.0.0)\n")
    commit("apps")

    assert_equal %w[examples/local test/fixtures/served], plan.apps
  end

  def test_a_lockfile_with_a_gem_server_or_a_repository_locks_a_third_partys_gem
    assert CIPlan.third_party?("GEM\n  remote: https://rubygems.org/\n  specs:\n    rack (3.2.9)\n")
    assert CIPlan.third_party?("GIT\n  remote: https://example.com/a.git\n  revision: #{'a' * 40}\n  specs:\n    a (1.0)\n")
    assert CIPlan.third_party?("PATH\n  remote: /opt/gems/a\n  specs:\n    a (1.0)\n")
    refute CIPlan.third_party?("PATH\n  remote: .\n  specs:\n    app (1.0)\n")
    refute CIPlan.third_party?("")
  end

  def test_a_check_that_passed_on_the_same_files_is_reused_from_that_run
    checks = plan(passed: { "passed-tests-x86_64-linux-d-tests-x86_64-linux" => "41" }, leg: "linux-x64").checks

    assert_equal({ run: false, from: "41", marker: "passed-tests-x86_64-linux-d-tests-x86_64-linux" }, checks.fetch("tests-x86_64-linux"))
    assert_equal({ run: true, from: nil, marker: "passed-runtime-android-d-runtime-android" }, checks.fetch("runtime-android"))
  end

  def test_the_aarch64_suites_run_only_in_a_releasing_run_or_one_that_moves_ruby
    refute plan(leg: "linux-arm64").checks.dig("tests-aarch64-linux", :run)
    write("CHANGELOG.md", CHANGELOG.sub("- One thing.\n", "- One thing.\n- Another.\n"))
    commit("entry")

    assert plan(leg: "linux-arm64").checks.dig("tests-aarch64-linux", :run)
  end

  def test_a_breaking_release_runs_the_phone_tests_whatever_their_files
    write("CHANGELOG.md", CHANGELOG.sub("- One thing.\n", "- One thing.\n- **Breaking:** Gone.\n"))
    commit("breaking")

    assert plan(passed: { "passed-ios-tests-d-ios-tests" => "7" }, leg: "macos").checks.dig("ios-tests", :run)
  end

  def test_a_legs_license_checks_run_when_one_of_its_runtimes_is_built
    passed = CIPlan::LEGS.fetch("windows-x64").to_h { |check| ["passed-#{check}-d-#{check}", "9"] }
    outputs = plan(passed:, leg: "windows-x64").outputs

    assert_equal [false, ""], [outputs.fetch("audit-windows-x64"), outputs.fetch("built")]
    passed.delete("passed-runtime-x64-mingw-ucrt-d-runtime-x64-mingw-ucrt")
    outputs = plan(passed:, leg: "windows-x64").outputs

    assert_equal [true, "x64-mingw-ucrt"], [outputs.fetch("audit-windows-x64"), outputs.fetch("built")]
  end

  def test_the_linux_leg_audits_every_runtime_when_the_audit_changed_and_only_those_built_otherwise
    passed = CIPlan::LEGS.fetch("linux-x64").to_h { |check| ["passed-#{check}-d-#{check}", "9"] }
    passed.delete("passed-runtime-ios-d-runtime-ios")

    assert_equal "ios", plan(passed:, leg: "linux-x64").outputs.fetch("audits")
    passed.delete("passed-audit-linux-x64-d-audit-linux-x64")

    assert_equal CIPlan::AUDITED.fetch("audit-linux-x64").join(" "), plan(passed:, leg: "linux-x64").outputs.fetch("audits")
  end

  # A proven run still builds the runtimes the release publishes.
  def test_a_proven_run_calls_for_no_check_but_the_runtimes_it_builds
    outputs = plan(leg: "macos").outputs(proven: true)

    assert_equal false, outputs.fetch("push")
    assert_equal "", outputs.fetch("apps")
    CIPlan::LEGS.fetch("macos").each { |check| assert_equal check.start_with?("runtime-"), outputs.fetch(check), check }
  end

  def test_an_unknown_leg_is_refused
    error = assert_raises(ArgumentError) { plan(leg: "beos") }

    assert_includes error.message, "linux-x64"
  end

  private def plan(passed: {}, leg: "linux-x64")
    git = lambda do |*arguments|
      out, status = Open3.capture2("git", "-C", @dir, *arguments)
      raise "git #{arguments.join(' ')} failed" unless status.success?

      out
    end
    CIPlan.new(leg:, base: "HEAD~1", inputs: Inputs.new, passed: Passed.new(passed), git:)
  end

  private def write(path, text)
    FileUtils.mkdir_p(File.dirname(File.join(@dir, path)))
    File.write(File.join(@dir, path), text)
  end

  private def commit(message, allow_empty: false)
    git("add", "-A")
    git("commit", "-q", "-m", message, *("--allow-empty" if allow_empty))
  end

  private def git(*)
    out, status = Open3.capture2e("git", "-C", @dir, *)
    raise out unless status.success?
  end
end
