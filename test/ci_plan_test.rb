# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "tmpdir"
require "yaml"
require_relative "../tasks/ci_plan"
require_relative "../tasks/mobile_parity"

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

  OUTFIT = "https://github.com/outfit-rb/builds/releases/download"
  SOURCES = "outfit:\n  version: 0.1.0\n  platforms:\n    x86_64-linux:\n      default:\n        url: #{OUTFIT}/v0.1.0/ruby-4.1.0-dev.x86_64_linux.tar.gz\n" \
    "zlib:\n  url: https://zlib.net/zlib-1.3.1.tar.gz\n"
  CHANGELOG = "# Changelog\n\n## [Unreleased]\n\n### Added\n\n- One thing.\n\n## [0.1.0] - 2026-01-01\n\n- Old.\n"

  VERSION_RB = "module Fledge\n  VERSION = \"%s\"\nend\n"

  def setup
    @dir = Dir.mktmpdir
    git("init", "-q")
    git("config", "user.email", "test@example.com")
    git("config", "user.name", "Test")
    write("runtime/sources.yml", SOURCES)
    write("CHANGELOG.md", CHANGELOG)
    write("lib/fledge/version.rb", format(VERSION_RB, "0.1.0"))
    write("examples/hello/main.rb", "puts 1\n")
    commit("before")
    commit("the push", allow_empty: true)
  end

  def teardown = FileUtils.rm_rf(@dir)

  # Each platform takes its ruby from Outfit's release, so moving the
  # outfit pin to another release moves the Ruby that platform's apps get.
  def test_a_move_of_the_outfit_pin_moves_ruby_and_runs_ruby_spec
    write("runtime/sources.yml", SOURCES.gsub("v0.1.0", "v0.2.0"))
    commit("move outfit")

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

  # test/fixtures/weave is the tests' alone: no step builds it.
  def test_a_changed_fixture_no_step_builds_is_no_app
    write("test/fixtures/weave/main.rb", "puts 1\n")
    write("test/fixtures/console_of_another/main.rb", "puts 1\n")
    commit("fixtures")

    assert_empty plan.apps
  end

  # An app ci.yml starts to build, or stops building, changes the list.
  def test_the_apps_planned_are_those_the_steps_of_ci_yml_build
    workflow = File.read(File.expand_path("../.github/workflows/ci.yml", __dir__))
    desktop = YAML.safe_load(workflow, aliases: true).dig("jobs", "check", "strategy", "matrix", "include").flat_map { |leg| leg.fetch("apps").split }
    named = workflow.scan(/contains\(steps\.(?:plan|phone)\.outputs\.apps, '([^']+)'\)/).flatten

    assert_includes named, "test/fixtures/real_gems"
    assert_equal (desktop.map { |app| app.sub(%r{/exe/.*\z}, "") } + named + MobileParity::APPS.map(&:path)).uniq.sort, CIPlan::BUILT_APPS
  end

  # An example that locks a gem from outside its folder is built by no
  # run (issue 323), whatever changed; a fixture's gem server, written
  # for the tests, is the fixture's own.
  def test_no_example_that_locks_a_third_partys_gem_is_built
    write("examples/basket/Gemfile.lock", "GEM\n  remote: https://rubygems.org/\n  specs:\n    rack (3.2.9)\n")
    write("examples/lota_pop/Gemfile.lock", "PATH\n  remote: ../../tmp/lota\n  specs:\n    lota (0.0.1)\n")
    write("examples/hello/Gemfile.lock", "PATH\n  remote: gems/own\n  specs:\n    own (1.0.0)\n")
    write("test/fixtures/real_gems/Gemfile.lock", "GEM\n  remote: https://gems.fledge.invalid/\n  specs:\n    relay (1.0.0)\n")
    commit("apps")

    assert_equal %w[examples/hello test/fixtures/real_gems], plan.apps
  end

  def test_a_lockfile_with_a_gem_server_or_a_repository_locks_a_third_partys_gem
    assert CIPlan.third_party?("GEM\n  remote: https://rubygems.org/\n  specs:\n    rack (3.2.9)\n")
    assert CIPlan.third_party?("GIT\n  remote: https://example.com/a.git\n  revision: #{'a' * 40}\n  specs:\n    a (1.0)\n")
    assert CIPlan.third_party?("PATH\n  remote: /opt/gems/a\n  specs:\n    a (1.0)\n")
    refute CIPlan.third_party?("PATH\n  remote: .\n  specs:\n    app (1.0)\n")
    refute CIPlan.third_party?("")
  end

  def test_a_check_that_passed_on_the_same_files_is_reused_from_that_run
    checks = plan(passed: { "passed-integration-x86_64-linux-d-integration-x86_64-linux" => "41" }, leg: "linux-x64").checks

    assert_equal({ run: false, from: "41", marker: "passed-integration-x86_64-linux-d-integration-x86_64-linux" }, checks.fetch("integration-x86_64-linux"))
    assert_equal({ run: true, from: nil, marker: "passed-runtime-android-d-runtime-android" }, checks.fetch("runtime-android"))
  end

  def test_the_aarch64_suites_run_only_in_a_releasing_run_or_one_that_moves_ruby
    refute plan(leg: "linux-arm64").checks.dig("integration-aarch64-linux", :run)
    write("CHANGELOG.md", CHANGELOG.sub("- One thing.\n", "- One thing.\n- Another.\n"))
    commit("entry")

    assert plan(leg: "linux-arm64").checks.dig("integration-aarch64-linux", :run)
  end

  # A move of the Ruby Fledge releases with runs every platform's suite,
  # which is why ci.yml has no full run on a schedule.
  def test_a_move_of_ruby_runs_the_suites_a_releasing_run_runs
    write("runtime/sources.yml", SOURCES.gsub("v0.1.0", "v0.2.0"))
    commit("move")

    CIPlan::RELEASING_ONLY.each do |check|
      leg = CIPlan::LEGS.find { |_, checks| checks.include?(check) }.first

      assert plan(leg:).checks.dig(check, :run), check
    end
  end

  def test_a_breaking_release_runs_the_phone_tests_whatever_their_files
    write("CHANGELOG.md", CHANGELOG.sub("- One thing.\n", "- One thing.\n- **Breaking:** Gone.\n"))
    commit("breaking")

    assert plan(passed: { "passed-ios-tests-d-ios-tests" => "7" }, leg: "macos").checks.dig("ios-tests", :run)
  end

  def test_a_legs_license_checks_run_when_one_of_its_runtimes_is_built
    passed = CIPlan::LEGS.fetch("linux-arm64").to_h { |check| ["passed-#{check}-d-#{check}", "9"] }
    outputs = plan(passed:, leg: "linux-arm64").outputs

    assert_equal [false, ""], [outputs.fetch("audit-linux-arm64"), outputs.fetch("built")]
    passed.delete("passed-runtime-aarch64-linux-d-runtime-aarch64-linux")
    outputs = plan(passed:, leg: "linux-arm64").outputs

    assert_equal [true, "aarch64-linux"], [outputs.fetch("audit-linux-arm64"), outputs.fetch("built")]
  end

  def test_the_linux_leg_audits_every_runtime_when_the_audit_changed_and_only_those_built_otherwise
    passed = CIPlan::LEGS.fetch("linux-x64").to_h { |check| ["passed-#{check}-d-#{check}", "9"] }
    passed.delete("passed-runtime-ios-d-runtime-ios")

    assert_equal "ios", plan(passed:, leg: "linux-x64").outputs.fetch("audits")
    passed.delete("passed-audit-linux-x64-d-audit-linux-x64")

    assert_equal CIPlan::AUDITED.fetch("audit-linux-x64").join(" "), plan(passed:, leg: "linux-x64").outputs.fetch("audits")
  end

  # A run its parent's proves checks and builds nothing, and takes every
  # runtime from that run, whose runtimes the release then publishes,
  # whatever runs built the same files.
  def test_a_proven_run_calls_for_nothing_and_takes_every_runtime_from_the_run_that_proves_it
    passed = { "passed-runtime-ios-d-runtime-ios" => "9" }

    %w[macos linux-x64].each do |leg|
      outputs = plan(passed:, leg:).outputs(proven: "42")

      assert_equal false, outputs.fetch("works")
      assert_equal "", outputs.fetch("apps")
      assert_equal "", outputs.fetch("built")
      assert_equal "", outputs.fetch("audits", "")
      CIPlan::LEGS.fetch(leg).each do |check|
        assert_equal false, outputs.fetch(check), check
        assert_equal "42", outputs.fetch("#{check}-from"), check if check.start_with?("runtime-")
      end
    end
  end

  # A leg whose every check passed on the same files has nothing to do
  # but hand on runtimes, so it runs on Linux (ADR 114);
  # the x86_64 Linux leg runs the gate on every push.
  def test_a_leg_whose_every_check_is_reused_is_idle_but_the_gates
    answers = CIPlan.every_leg(**context(passed: every_check_passed))

    assert_equal(%w[linux-arm64 macos windows-x64 windows-arm64], CIPlan.idle(answers))
    assert answers.dig("linux-x64", "works")
  end

  def test_a_leg_with_a_check_to_do_works
    passed = every_check_passed
    passed.delete("passed-integration-arm64-darwin-d-integration-arm64-darwin")

    refute_includes CIPlan.idle(CIPlan.every_leg(**context(passed:))), "macos"
  end

  # A runtime the x86_64 Linux leg builds is the Windows leg's to check.
  def test_a_windows_leg_works_when_its_runtime_is_built_on_linux
    passed = every_check_passed
    passed.delete("passed-runtime-x64-mingw-ucrt-d-runtime-x64-mingw-ucrt")

    assert_equal(%w[linux-arm64 macos windows-arm64], CIPlan.idle(CIPlan.every_leg(**context(passed:))))
  end

  # A leg of each architecture installs windowed_app's .deb, or its MSIX
  # packages, whenever the code that writes them changed since a run where
  # that passed, whatever else the leg reuses.
  def test_a_leg_whose_package_install_is_due_works
    passed = every_check_passed
    passed.delete("passed-deb-install-aarch64-linux-d-deb-install-aarch64-linux")
    passed.delete("passed-msix-install-aarch64-mingw-ucrt-d-msix-install-aarch64-mingw-ucrt")

    assert_equal(%w[macos windows-x64], CIPlan.idle(CIPlan.every_leg(**context(passed:))))
  end

  def test_every_leg_works_when_an_app_changed_or_ruby_moved
    write("examples/hello/main.rb", "puts 2\n")
    commit("hello")

    assert_empty CIPlan.idle(CIPlan.every_leg(**context(passed: every_check_passed)))
    write("runtime/sources.yml", SOURCES.gsub("v0.1.0", "v0.2.0"))
    commit("move")

    assert_empty CIPlan.idle(CIPlan.every_leg(**context(passed: every_check_passed)))
  end

  # The macOS leg records that a Mac accepts what each system's rcodesign
  # seals, so while it has yet to, every other leg seals an app for it.
  def test_every_leg_seals_an_app_while_the_macs_check_of_them_is_due
    assert(CIPlan.every_leg(**context(passed: every_check_passed)).values.none? { |outputs| outputs.fetch("seal") })
    passed = every_check_passed
    passed.delete("passed-seal-d-seal")
    answers = CIPlan.every_leg(**context(passed:))

    assert(answers.values.all? { |outputs| outputs.fetch("seal") && outputs.fetch("works") })
    assert(CIPlan.every_leg(proven: "42", **context(passed:)).values.none? { |outputs| outputs.fetch("seal") })
  end

  # The x64 Windows leg records that every makensis writes what NSIS's own
  # does, so while it has yet to, a leg of each system writes for it, and
  # ARM64 Windows, which runs the same makensis, doesn't.
  def test_a_leg_of_each_system_writes_setup_programs_while_the_comparison_is_due
    assert(CIPlan.every_leg(**context(passed: every_check_passed)).values.none? { |outputs| outputs.fetch("setup-program") })
    passed = every_check_passed
    passed.delete("passed-setup-program-d-setup-program")
    answers = CIPlan.every_leg(**context(passed:))

    assert_equal(%w[linux-x64 linux-arm64 macos windows-x64], answers.select { |_, outputs| outputs.fetch("setup-program") }.keys)
    assert_equal %w[windows-arm64], CIPlan.idle(answers)
    assert(CIPlan.every_leg(proven: "42", **context(passed:)).values.none? { |outputs| outputs.fetch("setup-program") })
  end

  # Each target's leg records that it loaded what another system compiled
  # for it, so while it has yet to, that system's leg compiles for it, and
  # for no target whose leg has.
  def test_a_platforms_gems_are_compiled_and_loaded_while_its_leg_has_yet_to_load_them
    assert(CIPlan.every_leg(**context(passed: every_check_passed)).values.all? { |outputs| outputs.fetch("cross-gems").empty? })
    passed = every_check_passed
    passed.delete("passed-cross-gems-aarch64-mingw-ucrt-d-cross-gems-aarch64-mingw-ucrt")
    answers = CIPlan.every_leg(**context(passed:))

    assert_equal({ "linux-x64" => "aarch64-mingw-ucrt" }, answers.transform_values { |outputs| outputs.fetch("cross-gems") }.reject { |_, targets| targets.empty? })
    assert answers.dig("windows-arm64", "cross-gems-aarch64-mingw-ucrt")
    refute answers.dig("windows-x64", "cross-gems-x64-mingw-ucrt")
    assert_equal %w[linux-arm64 macos windows-x64], CIPlan.idle(answers)
    assert(CIPlan.every_leg(proven: "42", **context(passed:)).values.all? { |outputs| outputs.fetch("cross-gems").empty? })
  end

  # A platform's gems are compiled on another system than its own, and
  # loaded by the leg that checks it.
  def test_each_platform_compiled_for_is_loaded_by_its_own_leg_of_another_system
    legs = YAML.load_file(File.expand_path("../.github/workflows/ci.yml", __dir__), aliases: true).dig("jobs", "check", "strategy", "matrix", "include")

    CIPlan::CROSS_COMPILERS.each do |compiler, platforms|
      platforms.each do |platform|
        loader = legs.find { |leg| leg.values_at("platform", "musl").include?(platform) }

        assert_includes CIPlan::LEGS.fetch(loader.fetch("leg")), "cross-gems-#{platform}"
        refute_equal legs.find { |leg| leg.fetch("leg") == compiler }.fetch("system"), loader.fetch("system"), platform
      end
    end
  end

  def test_in_a_proven_run_every_leg_is_idle
    assert_equal CIPlan::LEGS.keys, CIPlan.idle(CIPlan.every_leg(proven: "42", **context))
  end

  # A version commit's run proves nothing its parent's didn't, but the
  # Fledge app holds the version the commit writes, so every leg builds
  # it on its own kind of runner, and runs no gate and no check.
  def test_a_version_commits_run_builds_the_fledge_app_on_every_leg_and_nothing_else
    commit("chore: write v0.2.0 into the version files", allow_empty: true)
    answers = CIPlan.every_leg(proven: "42", **context)

    assert_empty CIPlan.idle(answers)
    answers.each do |leg, outputs|
      assert_equal [true, true, false], outputs.values_at("fledge-app", "works", "gate"), leg
      CIPlan::LEGS.fetch(leg).each { |check| assert_equal false, outputs.fetch(check), check }
    end
  end

  # In a run Cutter would release, a leg that checks something builds the
  # Fledge app too, and a leg that would be idle stays idle.
  def test_a_releasing_run_builds_the_fledge_app_on_the_legs_that_work
    add_entry("Another.")
    passed = every_check_passed
    passed.delete("passed-integration-arm64-darwin-d-integration-arm64-darwin")
    answers = CIPlan.every_leg(**context(passed:))

    assert_equal %w[linux-x64 macos], answers.select { |_, outputs| outputs.fetch("fledge-app") }.keys
    assert_equal %w[linux-arm64 windows-x64 windows-arm64], CIPlan.idle(answers)
  end

  # Cutter releases the first commit whose run passes after the commit that
  # writes the version, whatever its subject, so that run publishes an app
  # for every platform, and every leg builds one, on a runner of its own.
  def test_a_run_whose_files_state_the_releases_version_builds_the_fledge_app_on_every_leg
    released = "HEAD~3"
    add_entry("Another.")
    write("lib/fledge/version.rb", format(VERSION_RB, "0.1.1"))
    commit("chore: write v0.1.1 into the version files")
    commit("a later push", allow_empty: true)
    passed = every_check_passed
    answers = CIPlan.every_leg(**context(passed:, released:))

    refute plan(released:).release?
    assert plan(released:).publishes?
    assert(answers.values.all? { |outputs| outputs.fetch("release") && outputs.fetch("fledge-app") && outputs.fetch("works") })
    assert_empty CIPlan.idle(answers)
  end

  # Until the commit that writes the version, a run Cutter would release
  # from only after that commit builds the app where it checks anyway.
  def test_a_releasing_run_whose_files_state_the_last_releases_version_is_not_a_run_that_releases
    add_entry("Another.")
    commit("a later push", allow_empty: true)

    assert plan(released: "HEAD~2").releasing?
    refute plan(released: "HEAD~2").publishes?
  end

  # Cutter releases only what the changelog lists as new, so a version file
  # that differs from the last release's, with nothing new listed, starts
  # no runner for the app.
  def test_a_run_whose_files_state_another_version_but_lists_nothing_new_is_not_a_run_that_releases
    write("lib/fledge/version.rb", format(VERSION_RB, "0.1.1"))
    commit("raise the version by hand")
    answers = CIPlan.every_leg(**context)

    refute plan.releasing?
    refute plan.publishes?
    assert(answers.values.none? { |outputs| outputs.fetch("release") || outputs.fetch("fledge-app") })
  end

  def test_a_run_cutter_would_not_release_builds_no_fledge_app
    answers = CIPlan.every_leg(**context)

    assert(answers.values.none? { |outputs| outputs.fetch("fledge-app") })
  end

  def test_only_the_gate_leg_runs_the_gate
    answers = CIPlan.every_leg(**context)

    assert_equal %w[linux-x64], answers.select { |_, outputs| outputs.fetch("gate") }.keys
  end

  # The run the entry came in was green, and Cutter would still release
  # this one, whose files may have changed since.
  def test_a_run_that_adds_no_entry_is_releasing_while_the_last_release_lacks_one
    released = "HEAD~2"
    add_entry("Another.")
    commit("no entry", allow_empty: true)

    assert plan(released:).releasing?
    refute plan(released:).breaking?
    refute plan.releasing?
    assert plan(leg: "linux-arm64", released:).checks.dig("integration-aarch64-linux", :run)
    refute plan(leg: "linux-arm64", released:, passed: every_check_passed).checks.dig("integration-aarch64-linux", :run)
  end

  # Once a run that lists the breaking entry is green, only the phone
  # tests whose files changed run again.
  def test_a_run_after_a_green_breaking_one_reuses_the_phone_tests_and_builds_hello
    released = "HEAD~2"
    add_entry("**Breaking:** Gone.")
    commit("no entry", allow_empty: true)

    assert plan(released:).breaking?
    assert_equal %w[examples/hello], plan(released:).apps
    assert plan(leg: "macos", released:).checks.dig("ios-tests", :run)
    refute plan(leg: "macos", released:, passed: every_check_passed).checks.dig("ios-tests", :run)
  end

  def test_the_summary_says_what_the_run_was_compared_with_and_what_it_plans
    base = PlanBase::Base.new(commit: "abc", what: "a green run")
    released = PlanBase::Base.new(commit: "def", what: "the last release")
    says = -> { CIPlan.summary(base, released, CIPlan.every_leg(**context)) }

    assert_equal "Compared with abc, a green run. Apps planned: none. " \
      "Judged by what CHANGELOG.md lists since def, the last release, this run does no release's checks.", says.call
    add_entry("Another.")

    assert_includes says.call, "this run does a release's checks."
    add_entry("**Breaking:** Gone.")

    assert_includes says.call, "Apps planned: examples/hello."
    assert_includes says.call, "this run does a breaking release's checks."
  end

  # A check that two legs have a part in is named once.
  def test_the_checks_due_are_those_a_leg_does
    passed = every_check_passed
    %w[seal runtime-aarch64-linux integration-arm64-darwin].each { |check| passed.delete("passed-#{check}-d-#{check}") }

    assert_equal %w[audit-linux-arm64 audit-linux-x64 integration-arm64-darwin runtime-aarch64-linux seal], CIPlan.due(CIPlan.every_leg(**context(passed:))).sort
  end

  # Cutter's build cop takes a job that passed for one that did its work, and
  # reverts a commit by it, so nothing that any run does is left out of a run
  # by which it judges one, whatever passed before.
  def test_a_run_by_which_the_cop_judges_a_commit_does_every_check_on_every_leg
    answers = CIPlan::Whole.every_leg(**context(passed: every_check_passed))

    assert_empty CIPlan.idle(answers)
    answers.each do |leg, outputs|
      CIPlan::LEGS.fetch(leg).each { |check| assert_equal [true, ""], outputs.values_at(check, "#{check}-from"), check }
      assert_equal [true] * 5, outputs.values_at("ruby-spec", "fledge-app", "release", "seal", "works"), leg
      assert_equal CIPlan::BUILT_APPS.join(" "), outputs.fetch("apps")
    end
    assert_equal [%w[linux-x64], CIPlan::SETUP_LEGS], %w[gate setup-program].map { |name| answers.select { |_, outputs| outputs.fetch(name) }.keys }
    assert_equal CIPlan::AUDITED.fetch("audit-linux-x64").join(" "), answers.dig("linux-x64", "audits")
    CIPlan::CROSS_COMPILERS.each { |leg, platforms| assert_equal platforms.join(" "), answers.dig(leg, "cross-gems") }
  end

  # A third party's release could turn such a run red as it could any other,
  # and no other run builds the example.
  def test_a_run_by_which_the_cop_judges_a_commit_builds_no_example_that_locks_a_third_partys_gem
    write("examples/basket/Gemfile.lock", "GEM\n  remote: https://rubygems.org/\n  specs:\n    rack (3.2.9)\n")
    commit("apps")

    assert_equal CIPlan::BUILT_APPS - %w[examples/basket], CIPlan::Whole.new(leg: "macos", **context).apps
  end

  def test_an_unknown_leg_is_refused
    error = assert_raises(ArgumentError) { plan(leg: "beos") }

    assert_includes error.message, "linux-x64"
  end

  private def plan(leg: "linux-x64", **) = CIPlan.new(leg:, **context(**))

  # What a plan takes but its leg: the commit before HEAD is both the one
  # compared with and the last release, unless +released+ says otherwise.
  private def context(passed: {}, released: "HEAD~1")
    git = lambda do |*arguments|
      out, status = Open3.capture2("git", "-C", @dir, *arguments)
      raise "git #{arguments.join(' ')} failed" unless status.success?

      out
    end
    { base: "HEAD~1", released:, inputs: Inputs.new, passed: Passed.new(passed), git: }
  end

  private def every_check_passed
    CIPlan::LEGS.values.flatten.to_h { |check| ["passed-#{check}-d-#{check}", "9"] }
  end

  # Commits a new entry under Unreleased.
  private def add_entry(text)
    write("CHANGELOG.md", CHANGELOG.sub("- One thing.\n", "- One thing.\n- #{text}\n"))
    commit("entry")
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
